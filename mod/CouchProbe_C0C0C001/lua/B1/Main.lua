-- Couch co-op for inZOI: player 2 gets the right half, their own Zoi, camera and controller.
local M = {}
local shared = require("Shared")
local G = UE.UGameplayStatics
local time, frames, spent, ready, nextlook, nextfind = 0, 0, 0, 0, 0, 0
local world, pc2, cam
local family = {}           -- ids in household order
local one, two = nil, nil   -- which Zoi each player has
local body2                 -- player 2's Zoi in the world
local free = nil            -- where player 2 looks when not following their Zoi
local yaw, pitch, far = 45, -40, 620
local held, made = {}, {}
local refused = false
local tick = 0

local game = require("Game")
-- the game's log is inzoi_lua.log; without game.log only trouble is written there
local function say(s) if game.log or s:find("FAILED", 1, true) or s:find("switched off", 1, true) or s:find("no longer fits", 1, true) or s:find("checked the game", 1, true) then print("[couch] " .. s) end end
-- A part that keeps failing for 15 seconds without ever working is switched off until the next save is loaded, and the players are told.
local bad = {}
local function try(name, f)
    local b = bad[name]
    if b and b.off then return nil end
    local ok, r = pcall(f)
    if ok then bad[name] = nil; return r end
    if not b then b = { n = 0, since = time }; bad[name] = b; say(name .. " FAILED " .. tostring(r)) end
    b.n = b.n + 1
    if b.n >= 25 and time > b.since + 15 then b.off = true; say(name .. " is switched off after " .. b.n .. " tries"); shared.broke(name, false) end
    return nil
end
shared.nocmd, shared.partsoff = {}, {}      -- game commands that are gone, and the parts of the mod that are off because of it
function shared.broke(what, all)       -- all: two players cannot play at all
    shared.partsoff[what] = true
    local list = {}
    for k in pairs(shared.partsoff) do list[#list + 1] = k end
    table.sort(list)
    shared.nogo = shared.nogo or all
    shared.notice = { rest = 40, stuck = shared.nogo, text = table.concat(list, ", ") }
    say("no longer fits the game: " .. shared.notice.text)
end
function shared.checkup()
    if shared.gamebuild then return end
    local _, _, i = inzoi.cli.execute("system.get_info")
    shared.gamebuild = (i or ""):match('"game_version":"([^"]*)"') or "unknown"
    for _, part in ipairs(game.commands) do
        for k = 3, #part do
            local ok, m = inzoi.cli.execute("cli.help command=" .. part[k])
            if not ok and tostring(m):find("Unknown command", 1, true) then shared.nocmd[part[k]] = true; shared.broke(part[1], part[2]) end
        end
    end
    say("checked the game " .. shared.gamebuild .. " (played on " .. game.tested .. "): " .. (shared.notice and "NOT all there" or "all there"))
end
-- commands of the simulation side go through a Zoi's script there; the answer comes a moment later
shared.paint = function() end
local waiting, count = {}, 0
local function ask(line, f, whom)      -- whom: the Zoi that answers, player 1's unless told otherwise
    if not one then return end
    if shared.nocmd[line:match("^%S+")] then if f then try(line, function() f(nil) end) end return end
    count = count + 1
    waiting[count] = { f = f, line = line }
    inzoi.message.send_to_sim(one, "couch_ask", count .. " " .. (whom and "@" .. whom .. " " or "") .. line)
end
shared.answer = function(text)
    local n, ok, data = text:match("^(%d+) (%d) (.*)$")
    local w = n and waiting[tonumber(n)]
    if not w then return end
    waiting[tonumber(n)] = nil
    if ok ~= "1" then say(w.line .. " said no: " .. data:sub(1, 160)) end
    if w.f then try(w.line, function() w.f(ok == "1" and data or nil) end) end
end
local function find(id)
    for _, z in pairs(shared.list or {}) do
        local ok, i = pcall(function() local i = z:GetEntityId(); return type(i) == "number" and i or i.Value end)
        if ok and i == id then return z end
    end
end

-- controller 2
local function key(name)
    if not made[name] then local k = UE.FKey(); k.KeyName = name; made[name] = k end
    return made[name]
end
local function down(name) local ok, d = pcall(function() return pc2:IsInputKeyDown(key(name)) end); return ok and d end
local function pressed(name)
    local d = down(name)
    local ok, just = pcall(function() return pc2:WasInputKeyJustPressed(key(name)) end)      -- also catches a tap shorter than one slow frame
    if not ok then if not shared.nojust then shared.nojust = true; say("no just-pressed: " .. tostring(just)) end; just = false end
    d = d or just
    if time < (shared.intime or 0) + 0.4 then held[name] = true; return false end      -- the press that joined must not also open something
    local new = d and not held[name]
    held[name] = d
    return new
end
local function axis(name)
    local ok, v = pcall(function() return pc2:GetInputAnalogKeyState(key(name)) end)
    if not ok or math.abs(v) < 0.18 then return 0 end
    return (math.abs(v) - 0.18) / 0.82 * (v < 0 and -1 or 1)
end

-- the game's own "this one is selected" effect, also for player 2's Zoi
local function mark(z, on)
    if not z then return end
    try("icon", function()
        local fx = z.PlayerSelectedFxComponent
        if on then
            local mine = find(one)
            if mine and not fx:GetAsset() then fx:SetAsset(mine.PlayerSelectedFxComponent:GetAsset(), true) end
            if not fx:IsActive() then fx:Activate(true); say("icon on over " .. tostring(two)) end
        elseif fx:IsActive() then fx:Deactivate() end
    end)
end
local function take(id)
    if id == two then return end
    if body2 then mark(body2, false) end
    two, body2, free = id, find(id), nil
    say("player 2 has " .. tostring(id))
end
-- the next one of the family that player 1 does not have
local function nextzoi(from)
    local at = 0
    for i, id in ipairs(family) do if id == from then at = i end end
    for n = 1, #family do
        local id = family[(at + n - 1) % #family + 1]
        if id ~= one then return id end
    end
end
local function people()
    ask("household.get_members", function(data)
        if not data then return end
        family = {}
        for id, name in data:gmatch('"entity_id":(%d+),"first_name":"([^"]*)"') do family[#family + 1] = tonumber(id); shared.names[tonumber(id)] = name end
    end)
end
-- never two players on one Zoi: player 1 is sent back when they pick player 2's
local sent = 0
local function watch(now)
    if not now or now < 0 then return end
    if shared.turn then shared.turn.now = now; return end      -- player 2's Zoi is the active one on purpose
    if shared.goback then
        if now == shared.goback[1] then shared.goback = nil
        elseif time > shared.goback[2] then ask("entity.possess entity_id=" .. shared.goback[1]); shared.goback[2] = time + 3; return
        else return end
    end
    if pc2 and two and now == two then
        if time < sent or ready < 6 then return end   -- never while a place is loading: that hangs the game
        sent = time + 3
        local back = one ~= two and one or nextzoi(two)
        say("player 1 picked player 2's Zoi, back to " .. tostring(back))
        if back then ask("entity.possess entity_id=" .. back) end
        return
    end
    one = now
end

-- at the usual 67% the second view starts inside a pixel and the picture effects draw yellow dots there;
-- what was set before comes back when player 2 leaves
local PLAIN = { { "r.ScreenPercentage", "50" },   -- half size: player 2's half then starts on a whole pixel and tile
    { "r.Nanite.CustomDepth", "0" },   -- with two pictures the outline effect reads leftovers from this step: yellow dots in player 2's half
    -- light and mirrors one step below the best: two pictures cost twice as much, this looks the same and runs steadier. Two steps change the colour of the light.
    { "sg.GlobalIlluminationQuality", "3", most = 3 }, { "sg.ReflectionQuality", "3", most = 3 } }   -- never above what the player chose
local before = nil
local function plain_picture(on)
    if on == (before ~= nil) then return end
    local keep = {}
    for _, x in ipairs(PLAIN) do
        local value = x[2]
        if on then
            local _, _, d = inzoi.cli.execute("graphics.set_cvar name=" .. x[1])
            keep[x[1]] = (d or ""):match('"value":"([^"]*)"')
            if x.most and (tonumber(keep[x[1]]) or 0) <= x.most then keep[x[1]] = nil end
        else value = before[x[1]] end
        if value and (not on or keep[x[1]]) then
            local ok, m = inzoi.cli.execute("graphics.set_cvar name=" .. x[1] .. " value=" .. value)
            if not ok then say(x[1] .. " " .. tostring(m)) end
        end
    end
    before = on and keep or nil
    say(on and "plain picture on" or "own picture settings back")
end

-- when the game writes its settings file it writes what is in use at that moment: for that moment the player's own values are put back
function shared.ownvalues(f)
    local mine = {}
    for _, x in ipairs(PLAIN) do if before and before[x[1]] and x[1]:find("^sg%.") then mine[#mine + 1] = x end end
    for _, x in ipairs(mine) do inzoi.cli.execute("graphics.set_cvar name=" .. x[1] .. " value=" .. before[x[1]]) end
    local ok, e = pcall(f)
    for _, x in ipairs(mine) do inzoi.cli.execute("graphics.set_cvar name=" .. x[1] .. " value=" .. x[2]) end
    return ok, e
end
-- the game can set its own values again by itself (its settings page does): look at one of ours every second and put it back
function shared.plainguard()
    if not before or time < (shared.nextguard or 0) then return end
    shared.nextguard, shared.guardat = time + 1, (shared.guardat or 0) % #PLAIN + 1
    local x = PLAIN[shared.guardat]
    if not before[x[1]] then return end
    local _, _, d = inzoi.cli.execute("graphics.set_cvar name=" .. x[1])
    local now = (d or ""):match('"value":"([^"]*)"')
    if now and tonumber(now) ~= tonumber(x[2]) then
        say("picture setting slipped: " .. x[1] .. " was " .. now)
        inzoi.cli.execute("graphics.set_cvar name=" .. x[1] .. " value=" .. x[2])
    end
end

-- All places on the screen are written as on a 2560x1440 picture. The game lays its widgets out by the height of the picture, so one factor
-- turns those numbers into the widgets' own units. Wider or narrower pictures than 16:9: shared.wider says by how much, on the same scale
function shared.unit()
    if shared.unitat ~= frames then
        local _, w, h = G.GetPlayerController(world, 0):GetViewportSize(0, 0)
        if type(h) ~= "number" then w, h = _, w end      -- how the two numbers come back is up to the binding
        shared.unitat = frames; shared.unitis = UE.UWidgetLayoutLibrary.GetViewportScale(world) * 1440 / (type(h) == "number" and h > 100 and h or 1440)
        shared.wider = type(h) == "number" and h > 100 and w * 1440 / h - 2560 or 0
    end
    return shared.unitis
end
function shared.mid2(x) shared.unit(); return x + shared.wider / 2 end      -- a place that goes with the line between the halves
function shared.quarter() shared.unit(); return 640 + shared.wider / 4 end  -- half of a half: from the middle of the picture to the middle of player 1's
-- the game's own panels: each piece gets its own place while two play (measured on a 2560x1440 picture)
local MAP2 = false      -- player 2's own map; off while the crashes are being tracked down
local PLACE = {   -- the map first: smaller, in the corner
    WBP_Minimap = { 0.66, 38, 170, 4, 1 },
    -- name = { scale, point it is measured from (x, y), where that point goes (x, y) }
    WBP_PlayerInfo = { 0.8, 1138, 1412, 24, 1180 }, WBP_HUD_Autonomy = { 0.64, 918, 1045, 291, 1197 },
    WBP_PlayerProfile = { 0.8, 2307, 1412, 1280, 1412 },
    WBP_PlayerChangeWidget = { 1, 2490, 0, 1280, 0 }, BW_WBP_GalleryButton_1 = { 0.75, 2560, 0, 1774, 8 },      -- beside the bar at the top, not on it
    WBP_TimeController = { 0.75, 253, 1275, 1280, 96 },
    WBP_HUD_RelationshipList = { 0.84, 2520, 325, 1232, 290 },      -- player 1's people
    WBP_Bag = { 1, 1565, 1115, 1225, 1120 },      -- player 1's bag, else across the middle
    WBP_HUD_ScheduleControlBox_2 = { 0.75, 35, 1262, 35, 1132 },      -- "time for work": above the round buttons instead of behind them
}
PLACE.WBP_Mission = { 0.9, 1822, 1264, 490, 1020 }      -- homework and tasks: beside the button list, below the news
PLACE.WBP_Mission_Button = { 1, 2049, 646, 520, 470 }
PLACE.WBP_HUD_TimeAlert = { 0.75, 35, 1262, 375, 1132 }      -- the opening hours of their own business: next to that card
-- both players get the same panel from ui/Couch instead of these
local HIDE = { WBP_HUD_RegionInfo = true, WBP_Minimap_Button = true, WBP_HUD_Hope = true, WBP_HUD_PlayerDesire_List = true, WBP_HUD_PlayerDesire_C_0 = true, WBP_HUD_PlayerPortrait = true, WBP_ActionQueue = true, WBP_HUD_Player_BuffList = true, WBP_HUD_AIReason = true }
local hidden = {}
if not MAP2 then HIDE.WBP_Minimap = true end      -- a map for both players or for neither
-- player 1's round buttons stay the game's own, but unseen: our row is drawn exactly over them. Shift on screen, in 2560x1440
local UNSEEN = { WBP_HUD_Autonomy = {}, WBP_PlayerInfo = { BW_Button_Bag = { 0, 78 }, BW_Button_Vehicle = { 69, 24 }, BW_Button_SmartPhone = { 73, 51 }, BW_WBP_HUD_Schedule_Button = { 89, 23 } } }
local function unseen(w, n, on)
    for b, to in pairs(UNSEEN[n]) do
        local ok, e = pcall(function() w[b]:SetRenderTranslation(on and UE.FVector2D(to[1] / 1.3333, to[2] / 1.3333) or UE.FVector2D(0, 0)) end)
        if not ok then say("button " .. b .. " FAILED " .. tostring(e)) end
    end
    w:SetRenderOpacity(on and 0 or 1)
end
local function icons(w)      -- names of the pictures in player 1's own queue, to draw the same queue in our panel
    local t = {}
    local function first(v, depth)
        local n
        pcall(function() if v:GetName():find("Icon") then n = v.Brush.ResourceObject:GetName() end end)
        if n or depth > 8 then return n end
        local kids = 0
        pcall(function() kids = v:GetChildrenCount() end)
        for k = 0, kids - 1 do n = first(v:GetChildAt(k), depth + 1); if n then return n end end
        if kids == 0 then pcall(function() n = first(v.WidgetTree.RootWidget, depth + 1) end) end
        return n
    end
    pcall(function()
        local box = w.BW_ActionItemContainer
        for k = 0, box:GetChildrenCount() - 1 do t[#t + 1] = first(box:GetChildAt(k), 0) or "" end
    end)
    return t
end
local moved = {}
-- player 2's own minimap: a copy of the game's, centred on their Zoi and turned with their camera
local CITY = { Gangnam_Map = { 80000, 140000, 67500 } }      -- middle of the map picture and its size, measured in the game
local function numbers(m)
    local t = {}
    for k = 1, m.ScalarParameterValues:Length() do local v = m.ScalarParameterValues:Get(k); t[tostring(v.ParameterInfo.Name)] = v.ParameterValue end
    return t
end
local function alike(a, b, depth)      -- copy the pictures of one piece onto its twin
    if depth > 9 then return end
    pcall(function() if a.Brush and b.Brush then b:SetBrush(a.Brush) end end)
    pcall(function() b:SetVisibility(a:GetVisibility()) end)
    pcall(function() b:SetColorAndOpacity(a.ColorAndOpacity) end)
    pcall(function() b:SetBrushColor(a.BrushColor) end)
    local kids = 0
    pcall(function() kids = a:GetChildrenCount() end)
    for k = 0, kids - 1 do pcall(function() alike(a:GetChildAt(k), b:GetChildAt(k), depth + 1) end) end
    if kids == 0 then pcall(function() alike(a.WidgetTree.RootWidget, b.WidgetTree.RootWidget, depth + 1) end) end
end
local marks = {}
-- square instead of round: the city picture reaches past the corners and a frame that does not turn trims it
local MORE = 1.5
function shared.square(w, on)
    shared.squared = on
    local sheet = w.BW_ImageMinimap:GetParent()
    w.BW_OverlayRoot:GetParent():SetClipping(on and 1 or 0)
    sheet:SetClipping(on and 0 or 1)
    sheet:SetRenderTransformPivot(UE.FVector2D(0.5, 0.5))
    sheet:SetRenderScale(on and UE.FVector2D(MORE, MORE) or UE.FVector2D(1, 1))
    w.BW_ImageMinimap.Brush.ResourceObject:SetScalarParameterValue("Zoom", on and 0.2 * MORE or 0.2)
    w.BW_ImageCustomMask:SetRenderOpacity(on and 0 or 1); w.BW_Image_Frame:SetRenderOpacity(on and 0 or 1)
end
function shared.minimap(w)
    local c = shared.mapcopy
    if not c then
        local size = UE.USlateBlueprintLibrary.GetLocalSize(w:GetCachedGeometry())
        if size.X < 1 then return end
        c = UE.UWidgetBlueprintLibrary.Create(world, w:GetClass(), pc2)
        c:AddToPlayerScreen(50)
        c:SetDesiredSizeInViewport(size)
        c:SetRenderTransformPivot(UE.FVector2D(1, 0)); c:SetRenderScale(UE.FVector2D(0.66, 0.66))
        c:SetPositionInViewport(UE.FVector2D(-2.4, 0.6), false)      -- this also resets the corner, so the corner comes after it
        local a = UE.FAnchors(); a.Minimum = UE.FVector2D(1, 0); a.Maximum = UE.FVector2D(1, 0)
        c:SetAnchorsInViewport(a)
        c:SetAlignmentInViewport(UE.FVector2D(1, 0))
        shared.mapcopy, marks = c, {}
        c.BW_ImageCustomMask:SetBrush(w.BW_ImageCustomMask.Brush)      -- the ring: the game fills it in later, a copy stays white
        c.BW_ImageMinimap:SetBrush(w.BW_ImageMinimap.Brush)
        local ok, e = pcall(function()
            local from = w.BW_ImageMinimap.Brush.ResourceObject
            local own = UE.UKismetMaterialLibrary.CreateDynamicMaterialInstance(world, from.Parent)
            own:K2_CopyMaterialInstanceParameters(from, false)
            c.BW_ImageMinimap:SetBrushFromMaterial(own)
        end)
        if not ok then say("own map picture FAILED " .. tostring(e)) end
        for _, n in ipairs({ "BW_ImageCustomMask", "BW_Image_Frame", "BW_ImageMinimap" }) do
            pcall(function()
                local a1, b1 = w[n], c[n]
                local g = UE.USlateBlueprintLibrary.GetLocalSize(a1:GetCachedGeometry())
                if n ~= "BW_ImageMinimap" then
                    b1.Slot:SetHorizontalAlignment(a1.Slot.HorizontalAlignment); b1.Slot:SetVerticalAlignment(a1.Slot.VerticalAlignment); b1.Slot:SetPadding(a1.Slot.Padding)
                    b1:SetRenderScale(a1.RenderTransform.Scale); b1:SetDesiredSizeOverride(g)
                end
            end)
        end
        local x = c.BW_ImageMinimap.Brush.ResourceObject
        say("second minimap made: " .. x:GetName() .. " with " .. x.TextureParameterValues:Length() .. " picture(s)")
    end
    shared.mapfrom = w
    shared.square(c, true)
    -- the places: same markers, shifted by how far the two Zois are apart
    local box, mine = w.BW_OverlayMinimap, c.BW_OverlayMinimap
    for k = 0, box:GetChildrenCount() - 1 do
        local m = box:GetChildAt(k)
        local n = m:GetName()
        if n:find("SiteMark") and not marks[n] then
            local twin = UE.UWidgetBlueprintLibrary.Create(world, m:GetClass(), pc2)
            local slot = mine:AddChildToOverlay(twin)
            slot:SetHorizontalAlignment(m.Slot.HorizontalAlignment); slot:SetVerticalAlignment(m.Slot.VerticalAlignment)
            alike(m, twin, 0)
            marks[n] = { m, twin }
            local t = m.RenderTransform
            if not shared.told then shared.told = true; say(string.format("mark at %.1f,%.1f angle %.1f box angle %.1f player yaw %.1f", t.Translation.X, t.Translation.Y, t.Angle, box.RenderTransform.Angle, G.GetPlayerController(world, 0).PlayerCameraManager:GetCameraRotation().Yaw)) end
        end
    end
    -- the face in the middle
    if shared.facefor ~= two then
        for k, id in ipairs(family) do
            local face = id == two and shared.faces and shared.faces[k]
            if face then
                shared.facefor = two
                local a, b = face.BW_WBP_Portrait.BW_Image_Portrait.Brush.ResourceObject, c.BW_PlayerPortraitImage:GetDynamicMaterial()
                for k2 = 1, a.TextureParameterValues:Length() do
                    local v = a.TextureParameterValues:Get(k2)
                    if tostring(v.ParameterInfo.Name) == "MainTex" then b:SetTextureParameterValue("MainTex", v.ParameterValue) end
                end
            end
        end
    end
end
local function turnmap()
    local c, w = shared.mapcopy, shared.mapfrom
    local at = shared.simpos
    if body2 then pcall(function() at = body2:K2_GetActorLocation() end) end
    if not (c and w and at) then return end
    pcall(function() c:SetVisibility(shared.nomap and 2 or 4) end)
    local ok, e = pcall(function()
        local city = CITY.Gangnam_Map
        local l, first = at, numbers(w.BW_ImageMinimap.Brush.ResourceObject)
        local x, y = (l.Y + city[1]) / city[3], (city[2] - l.X) / city[3]
        local m = c.BW_ImageMinimap.Brush.ResourceObject
        m:SetScalarParameterValue("X", x); m:SetScalarParameterValue("Y", y)
        -- the game turns every map with player 1's camera, so the layer around it takes the difference
        local turn = yaw + w.BW_OverlayMinimap.RenderTransform.Angle
        c.BW_OverlayRoot:SetRenderTransformAngle(-turn)
        -- the city picture lies at an angle; the game resets that on a copy, so its frame gets it
        local tilt = w.BW_ImageMinimap.RenderTransform.Angle
        c.BW_ImageMinimap:GetParent():SetRenderTransformAngle(tilt - c.BW_ImageMinimap.RenderTransform.Angle)
        local ct, st = math.cos(math.rad(tilt)), math.sin(math.rad(tilt))
        -- the face stays upright; the arrow follows player 2's Zoi, swinging around the middle of the face
        c.BW_PlayerPortraitImage:GetParent():SetRenderTransformAngle(turn)
        c.BW_Panel_VisionCone:SetRenderTransformAngle(turn)
        local ring = c.BW_Panel_CharacterDirection
        local arrow = ring:GetChildAt(0)
        local facing = 0
        pcall(function() facing = body2:K2_GetActorRotation().Yaw end)
        local swing = facing - yaw + turn - ring.RenderTransform.Angle
        local far1, a1 = 19.5, math.rad(swing)      -- how far the arrow sits from the middle of the face
        arrow:SetRenderTransformAngle(swing)
        arrow:SetRenderTranslation(UE.FVector2D(far1 * math.sin(a1), -far1 * math.cos(a1)))
        local wide = UE.USlateBlueprintLibrary.GetLocalSize(c.BW_ImageMinimap:GetCachedGeometry()).X * MORE / first.Zoom
        for _, p in pairs(marks) do
            local t = p[1].RenderTransform.Translation
            local dx, dy = (x - first.X) * wide, (y - first.Y) * wide
            p[2]:SetRenderTranslation(UE.FVector2D(t.X - (dx * ct - dy * st), t.Y - (dx * st + dy * ct)))
            p[2]:SetRenderTransformAngle(turn)      -- the icons already turn with player 1's camera
        end
    end)
    if not ok and shared.maperr ~= e then shared.maperr = e; say("map FAILED " .. tostring(e)) end
end

-- with a controller the game picks what is in the middle of the whole screen, which is the line between the halves: put that spot in the middle of player 1's half.
-- Only when the game has just put the mouse in the exact middle, so a mouse in someone's hand is left alone
function shared.aim(on)
    local p = G.GetPlayerController(world, 0)
    local _, w, h = pcall(function() return p:GetViewportSize(0, 0) end)
    if type(w) ~= "number" or w < 1 then return end
    local dot = shared.dot
    if on then      -- in a menu the mouse stays where it is: moving it closes the menu. One that is just opening centres it a moment before it shows
        local busy = not (dot and dot.w:IsVisible())
        for _, l in pairs(shared.lists or {}) do if l.w:IsVisible() then busy = true end end
        if busy then
            shared.still = nil
            -- over the shoulder there is no pointer, but the unseen mouse would lie on the menu that opens and close it again. To the left edge with it: the frame starts on whatever is nearest to the mouse, and that has to be the menu
            if dot and not dot.w:IsVisible() and p:GetViewTarget():GetClass():GetName():find("Character") then
                for _, l in pairs(shared.lists or {}) do if l.w:IsVisible() then return end end
                local seen, x, y = p:GetMousePosition(0, 0)
                if seen and (math.abs(y - h / 2) < 3 and (math.abs(x - w / 4) < 3 or math.abs(x - w / 2) < 3) or math.abs(x - w * 0.7) < 3 and math.abs(y - h * 0.25) < 3) then p:SetMouseLocation(6, math.floor(h * 0.6)) end
            end
            return
        end
    end
    local seen, x, y = p:GetMousePosition(0, 0)
    local from, to = on and w / 2 or w / 4, on and w / 4 or w / 2
    local there = seen and math.abs(x - from) < 3 and math.abs(y - h / 2) < 3
    if not there then shared.still = nil elseif on and not shared.still then shared.still = time; there = false elseif on and time - shared.still < 0.35 then there = false end
    if there then shared.still = nil; p:SetMouseLocation(math.floor(to), math.floor(h / 2)); end
    if dot and dot.on ~= on then
        dot.on = on
        local by = UE.FVector2D(on and -w / 4 / UE.UWidgetLayoutLibrary.GetViewportScale(world) or 0, 0)
        dot.w.Point:SetRenderTranslation(by); dot.w.Raticle:SetRenderTranslation(by)
    end
end
-- the game starts the frame of a menu that opens on what lies nearest to the middle of the screen, and here that is the people bar.
-- So while player 1 opens an action menu, the parts between the two halves cannot be selected
function shared.calm(on)
    local p = G.GetPlayerController(world, 0)
    local c = shared.calmed
    local x = on and p:WasInputKeyJustPressed(key("Gamepad_FaceButton_Left"))
    if x then shared.area = not shared.area elseif on and p:WasInputKeyJustPressed(key("Gamepad_FaceButton_Right")) then shared.area = nil end
    if c then
        if on then      -- giving them back while the menu is open closes it
            for _, l in pairs(shared.lists or {}) do if l.w:IsVisible() then c.t = time - 0.6; return end end
            if not x and time - c.t < 0.9 then return end
        end
        shared.calmed = nil
        for _, o in ipairs(c) do pcall(function() if o.w:GetVisibility() == 3 then o.w:SetVisibility(o.v) end end) end
        return
    end
    if not on or shared.area or shared.building then return end
    if not (p:WasInputKeyJustPressed(key("Gamepad_DPad_Down")) or p:WasInputKeyJustPressed(key("Gamepad_FaceButton_Bottom"))) then return end
    for _, l in pairs(shared.lists or {}) do if l.w:IsVisible() then return end end
    c = { t = time }
    for _, w in pairs(shared.mid or {}) do pcall(function() local v = w:GetVisibility(); if v == 0 or v == 4 then w:SetVisibility(3); c[#c + 1] = { w = w, v = v } end end) end
    shared.calmed = c
end
-- the cat's card points at a button in the middle: as far left and up as it takes to lie in player 1's half, above the panel
-- (player 1's list of buttons: there for 12 seconds after joining like player 2's, and for 6 when another set of buttons applies)
function shared.guidefit(on)
    local g = shared.guide
    local root = g.w.WidgetTree.RootWidget
    if not on then root:SetRenderOpacity(1); shared.guide = nil; return end
    local page = g.w.BW_WidgetSwitcher_ControlGuide:GetActiveWidgetIndex()
    if g.page ~= page then g.till = math.max(g.till, time + 6); g.page = page; say("button list " .. page) end
    if not g.seen then if g.w:IsVisible() then g.seen = true end; g.till = time + 12 end      -- the game may still be hiding it right after joining
    local o = math.max(0, math.min(1, g.till - time))
    if o ~= g.o then g.o = o; root:SetRenderOpacity(o) end
end
function shared.catfit()
    local c = shared.cat
    if not c.w:IsVisible() then c.told = nil; c.at = time + 0.4; c.x, c.y = -206, -258; return end      -- the usual shift is there before it comes, measured again when it has landed
    if time < (c.at or 0) then return end      -- it flies in, and what is measured is a picture or two old
    local d, g = shared.unit(), c.w.BW_Panel_Tooltip:GetCachedGeometry()      -- the card itself, not the sheet it lies on
    local size = UE.USlateBlueprintLibrary.GetLocalSize(g)
    if size.X < 1 then return end
    local px, vp = UE.FVector2D(0, 0), UE.FVector2D(0, 0)
    local a, b = UE.USlateBlueprintLibrary.LocalToViewport(world, g, UE.FVector2D(0, 0), px, vp)
    local o = type(b) == "userdata" and b or vp
    local wx, wy, l, t = size.X * d, size.Y * d, o.X * d - c.x, o.Y * d - c.y
    if l < 0 or l > 2560 + shared.wider or t < 0 or t > 1440 then l, t, wx, wy = 830, 1110, 611, 273 end      -- still on its way: where it always ends up
    local x, y = math.min(0, shared.mid2(1235) - l - wx), math.min(0, 1125 - t - wy)
    if not c.told then c.told = true; say(string.format("the cat at %.0f,%.0f size %.0f,%.0f moves %.0f,%.0f", l, t, size.X * d, size.Y * d, x, y)) end
    if math.abs(x - c.x) > 2 or math.abs(y - c.y) > 2 then c.x, c.y = x, y; c.at = time + 0.3 end
    c.w:SetRenderTranslation(UE.FVector2D(c.x / d, c.y / d))
end
-- the card about a thing player 1 points at follows the pointer, out of the picture and behind the panel too
function shared.itemfit()
    local c = shared.item
    if not c.w:IsVisible() then return end
    local g = c.w.BW_ObjectEntryTooltipWidget:GetCachedGeometry()
    local size = UE.USlateBlueprintLibrary.GetLocalSize(g)
    if size.X < 1 then return end
    local d, px, vp = shared.unit(), UE.FVector2D(0, 0), UE.FVector2D(0, 0)
    local a, b = UE.USlateBlueprintLibrary.LocalToViewport(world, g, UE.FVector2D(0, 0), px, vp)
    local o = type(b) == "userdata" and b or vp
    local l, t = o.X * d - c.x, o.Y * d - c.y
    local x = math.max(24, math.min(l, shared.mid2(1235) - size.X * d)) - l
    local y = math.max(90, math.min(t, 1125 - size.Y * d)) - t
    if math.abs(x - c.x) > 4 or math.abs(y - c.y) > 4 then
        c.x, c.y = x, y; c.w:SetRenderTranslation(UE.FVector2D(x / d, y / d))
        if not c.told then c.told = true; say(string.format("item card at %.0f,%.0f size %.0f,%.0f moves %.0f,%.0f", l, t, size.X * d, size.Y * d, x, y)) end
    end
end
-- player 1's people: while they pick whom to call the game puts the list further right; its close button tells where it is
function shared.peoplefit()
    local c = shared.people
    if not c.w:IsVisible() then c.at = time + 0.2; return end
    if time < c.at then return end      -- what it measures is a picture or two old
    local g = c.w.BW_Button_Close:GetCachedGeometry()
    local size = UE.USlateBlueprintLibrary.GetLocalSize(g)
    if size.X < 1 then return end
    local d, px, vp = shared.unit(), UE.FVector2D(0, 0), UE.FVector2D(0, 0)
    local a, b = UE.USlateBlueprintLibrary.LocalToViewport(world, g, UE.FVector2D(size.X / 2, 0), px, vp)
    local o = type(b) == "userdata" and b or vp
    local by = math.min(0, shared.mid2(1200) - (o.X * d - c.by))
    if math.abs(by - c.by) > 12 then
        local t = c.w.RenderTransform.Translation
        c.w:SetRenderTranslation(UE.FVector2D(t.X + (by - c.by) / d, t.Y))
        say(string.format("people list moved %.0f, was %.0f", by, c.by)); c.by = by; c.at = time + 0.2
    end
end
-- the game opens an action menu next to what player 1 points at, wide enough to run into player 2's half: it slides left just far enough
local PARTS = { ObjectPanel = { "ListView" }, TalkPanel = { "BW_Panel_Random", "BW_ScrollBox_Category", "BW_SizeBox_List" }, ZoiInfomation = {} }
-- seen from above it always opens right beside the pointer, and closes at once when it moves there: so it is put in place before it opens
local READY = { ObjectPanel = { -274, 0 }, TalkPanel = { -629, 0 }, ZoiInfomation = { 0, 0 } }
local SLIDE = { ObjectPanel = 830, TalkPanel = 1185 }      -- how wide each one gets with everything open, on a 2560x1440 picture
function shared.slide(on)
    local all = { ZoiInfomation = shared.info }      -- the card about whoever player 1 points at; not a menu, so not one of the lists
    for n, x in pairs(shared.lists or {}) do all[n] = x end
    for n, x in pairs(all) do
        local ok, e = pcall(function()
            local w = x.w
            if not on then w:SetRenderTranslation(UE.FVector2D(0, 0)); x.by = 0; x.up = 0; return end
            local above = not G.GetPlayerController(world, 0):GetViewTarget():GetClass():GetName():find("Character")
            if not w:IsVisible() then
                local by, up = above and READY[n][1] or 0, above and READY[n][2] or 0
                if x.by ~= by or x.up ~= up then x.by, x.up = by, up; local d = shared.unit(); w:SetRenderTranslation(UE.FVector2D(by / d, up / d)) end
                return
            end
            local d, left, low = shared.unit(), nil, nil
            for _, part in ipairs(PARTS[n]) do
                local ok, g = pcall(function() return w[part]:IsVisible() and w[part]:GetCachedGeometry() end)
                if ok and g and UE.USlateBlueprintLibrary.GetLocalSize(g).X >= 1 then
                    local px, vp = UE.FVector2D(0, 0), UE.FVector2D(0, 0)
                    local a, b = UE.USlateBlueprintLibrary.LocalToViewport(world, g, UE.FVector2D(0, 0), px, vp)
                    local o = type(b) == "userdata" and b or vp
                    if math.abs(o.X) > 0.5 then left = math.min(left or 9999, o.X * d - x.by); low = math.max(low or 0, (o.Y + UE.USlateBlueprintLibrary.GetLocalSize(g).Y) * d - (x.up or 0)) end      -- where it would be by itself
                end
            end
            if n == "ZoiInfomation" then      -- its parts cannot be asked for by name: the card itself starts 107 further left than what is seen
                local g, px, vp = w:GetCachedGeometry(), UE.FVector2D(0, 0), UE.FVector2D(0, 0)
                if UE.USlateBlueprintLibrary.GetLocalSize(g).X < 1 then return end
                local a, b = UE.USlateBlueprintLibrary.LocalToViewport(world, g, UE.FVector2D(0, 0), px, vp)
                local o = type(b) == "userdata" and b or vp
                left, low = o.X * d - x.by + 107, o.Y * d - (x.up or 0) + 480      -- about as tall as it gets
            end
            if not left then return end
            local by = math.min(0, shared.mid2(1250) - x.wide - left)
            local up = 0
            if above then
                if left + READY[n][1] > 0 and left + READY[n][1] + x.wide < shared.mid2(1330) then by, up = READY[n][1], READY[n][2] end
            end
            if low then up = math.min(up, 1150 - low) end      -- not behind the panel at the bottom
            if math.abs(by - x.by) > 2 or math.abs(up - (x.up or 0)) > 2 then x.by, x.up = by, up; w:SetRenderTranslation(UE.FVector2D(by / d, up / d)); say(string.format("slide %s from %.0f by %.0f, bottom %.0f up %.0f", n, left, by, low or 0, up)) end
        end)
        if not ok then if n == "ZoiInfomation" then shared.info = nil else shared.lists[n] = nil end say("slide " .. n .. " FAILED " .. tostring(e)) end
    end
    if not on then shared.lists, shared.info = nil, nil end
end
local function windows(on)
    local all = UE.TArray(UE.UUserWidget)
    UE.UWidgetBlueprintLibrary.GetAllWidgetsOfClass(world, all, UE.UUserWidget, false)
    for i = 1, all:Length() do
        local w = all:Get(i)
        local n = w:GetName()
        local p = PLACE[n]
        if p and on and not moved[n] then
            local ok, m = pcall(function()
                local g = w:GetCachedGeometry()
                local size = UE.USlateBlueprintLibrary.GetLocalSize(g)
                local px, vp = UE.FVector2D(0, 0), UE.FVector2D(0, 0)
                local a, b = UE.USlateBlueprintLibrary.LocalToViewport(world, g, UE.FVector2D(0, 0), px, vp)
                local o = type(b) == "userdata" and b or vp
                local d = shared.unit()
                if size.X < 1 then return end      -- not laid out yet
                say(string.format("piece %s at %.0f,%.0f size %.0f,%.0f scale %.3f", n, o.X, o.Y, size.X, size.Y, d))
                -- the game holds its pieces to the left edge, the middle or the right edge; ours go to the left edge or the middle
                local from = p[2] + (p[2] > 1800 and shared.wider or p[2] > 640 and shared.wider / 2 or 0)
                local to = p[4] + (p[4] > 1200 and shared.wider / 2 or 0)
                w:SetRenderTransformPivot(UE.FVector2D(0, 0))
                w:SetRenderScale(UE.FVector2D(p[1], p[1]))
                w:SetRenderTranslation(UE.FVector2D(to / d + p[1] * (o.X - from / d) - o.X, p[5] / d + p[1] * (o.Y - p[3] / d) - o.Y))
                moved[n] = true
                if not UNSEEN[n] then shared.mid = shared.mid or {}; shared.mid[n] = w end
                if UNSEEN[n] then unseen(w, n, true) end
            end)
            if not ok then moved[n] = true; say("piece " .. n .. " FAILED " .. tostring(m)) end
        elseif p and not on and moved[n] then
            pcall(function()
                w:SetRenderScale(UE.FVector2D(1, 1)); w:SetRenderTranslation(UE.FVector2D(0, 0)); w:SetRenderTransformPivot(UE.FVector2D(0.5, 0.5))
                if UNSEEN[n] then unseen(w, n, false) end
            end)
        end
        if on and MAP2 and n == "WBP_Minimap" then try("second minimap", function() shared.minimap(w) end) end
        if on and n:find("^BW_WBP_PortraitEntry_%d$") then shared.faces = shared.faces or {}; shared.faces[tonumber(n:match("%d$")) + 1] = w end
        if on and n:find("^WBP_Common_Pointer_C") and not (shared.dot and shared.dot.name == n) then shared.dot = { w = w, name = n } end
        local list = on and n:match("^WBP_Interaction_(%a+)_C") or on and n:match("^WBP_(Talk%a*Panel)_C")
        if list then
            shared.lists = shared.lists or {}
            if SLIDE[list] and not (shared.lists[list] and shared.lists[list].name == n) then shared.lists[list] = { w = w, name = n, wide = SLIDE[list], by = 0 } end
        end
        if on and n:find("^WBP_Interaction_ZoiInfomation_C") and not (shared.info and shared.info.name == n) then shared.info = { w = w, name = n, wide = 340, by = 0 } end
        if n:find("^WBP_MobileMode_C") then      -- player 1's phone: kept in their half
            pcall(function()
                local d = shared.unit()
                w:SetRenderTranslation(UE.FVector2D(on and -shared.mid2(1280) / d or 0, 0))
                if on and not shared.phonetold then shared.phonetold = true; say("phone " .. n .. " moved") end
            end)
        end
        if n:find("^WBP_Common_RadialMenu_C_") then      -- player 1's round menu: the middle of their half
            pcall(function()
                w:SetRenderTranslation(UE.FVector2D(on and -shared.quarter() / shared.unit() or 0, 0))
                local d, p = shared.unit(), w.BW_Text_MenuTitle
                for _ = 1, 8 do p = p:GetParent() end      -- the outermost part: two dark sheets, the ring, the button help
                for k = 0, 1 do
                    local sheet = p:GetChildAt(k)
                    sheet:SetRenderTransformPivot(UE.FVector2D(on and 0 or 0.5, on and 0 or 0.5)); sheet:SetRenderScale(UE.FVector2D(on and 0.5 or 1, 1))
                    sheet:SetRenderTranslation(UE.FVector2D(on and shared.quarter() / d or 0, 0))
                end
                for k = 2, p:GetChildrenCount() - 1 do
                    if p:GetChildAt(k):GetName() == "BW_CommonHardwareVisibilityBorder_Guide" then p:GetChildAt(k):SetRenderTranslation(on and UE.FVector2D(1190 / d, 135 / d) or UE.FVector2D(0, 0)) end
                end
            end)
        end
        if on and n == "WBP_Controller_KeyGuide" and not shared.guide then shared.guide = { w = w, till = time + 12 } end
        if n == "WBP_Controller_KeyGuide" then      -- player 1's button list: up a little, the card about work covers its last line (the map above it is off)
            pcall(function() w:SetRenderTranslation(UE.FVector2D(0, on and -110 / shared.unit() or 0)) end)
        end
        if n == "BW_WBP_InteractionRabbitHole" then shared.hole = on and w or nil end
        if n == "BW_WBP_InteractionRabbitHole" then      -- what to do at school or work: below the "Currently out" card
            pcall(function() w:SetRenderTranslation(UE.FVector2D(0, on and 100 / shared.unit() or 0)) end)
        end
        if n:find("CatAlert") and not n:find("^BW_") then      -- the cat warns: in player 1's half, above the panel
            if on then if not (shared.cat and shared.cat.name == n) then shared.cat = { w = w, name = n, x = 0, y = 0 } end
            else shared.cat = nil; pcall(function() w:SetRenderTranslation(UE.FVector2D(0, 0)) end) end
        end
        if on and n:find("^WBP_Common_ObjectDescriptionPopUp_C") and not (shared.item and shared.item.name == n) then shared.item = { w = w, name = n, x = 0, y = 0 } end
        if on and n == "WBP_HUD_RelationshipList" and moved[n] and not shared.people then shared.people = { w = w, by = 0, at = time + 0.4 } end
        if on and n:find("^WBP_InteractionMarkerCanvas_C") and not (shared.marks and shared.marks.name == n) then shared.marks = { w = w, name = n, seen = {} } end
        if n:find("^WBP_Interaction_SiteInfoButton_C") then      -- signs over places: only what stands in player 1's own half
            if on then shared.signs = shared.signs or {}; shared.signs[n] = w else pcall(function() w:SetRenderOpacity(1); w:SetRenderScale(UE.FVector2D(1, 1)) end) end
        end
        if n:find("^WBP_ToastMessage_C") then      -- short messages across the middle ("You cannot move here."): on the half of whoever chose something last
            pcall(function()
                local d = shared.unit()
                local inner = w.WidgetTree.RootWidget      -- the outside is moved by the game itself while a message comes and goes
                inner:SetRenderTransformPivot(UE.FVector2D(0.5, on and 0 or 0.5)); inner:SetRenderScale(on and UE.FVector2D(0.72, 0.72) or UE.FVector2D(1, 1))
                inner:SetRenderTranslation(on and UE.FVector2D((time < (shared.did or -9) + 4 and 1 or -1) * shared.quarter() / d, 100 / d) or UE.FVector2D(0, 0))
            end)
        end
        if n:find("^WBP_Common_StartToast_C") then      -- "Now open for business.": player 1's shop, so their half
            pcall(function()
                local d, inner = shared.unit(), w.WidgetTree.RootWidget
                inner:SetRenderTransformPivot(UE.FVector2D(0.5, on and 0.25 or 0.5)); inner:SetRenderScale(on and UE.FVector2D(0.6, 0.6) or UE.FVector2D(1, 1))
                inner:SetRenderTranslation(on and UE.FVector2D(-shared.quarter() / d, 110 / d) or UE.FVector2D(0, 0))
            end)
        end
        if n:find("^WBP_Mobile_CallAlert_C") then      -- somebody calls: in player 1's half, small enough to keep its two buttons above the panel
            pcall(function()
                local d = shared.unit()
                w:SetRenderTransformPivot(UE.FVector2D(0, 0)); w:SetRenderScale(on and UE.FVector2D(0.8, 0.8) or UE.FVector2D(1, 1))
                w:SetRenderTranslation(on and UE.FVector2D((shared.quarter() - 0.8 * (2093 + shared.wider)) / d, (125 - 0.8 * 88) / d) or UE.FVector2D(0, 0))
            end)
        end
        if n == "WBP_ActivityFeedNotification" then      -- news: on the half of the player it is about
            pcall(function()
                local d = shared.unit()
                local who = tostring(w.BW_Text_ReceiverName:GetText())
                local his = on and two and (shared.names[two] or "") ~= "" and who:find(shared.names[two], 1, true) == 1
                if on and w:IsVisible() and shared.news ~= who then shared.news = who; say("news for '" .. who .. "'") end
                w:SetRenderTranslation(UE.FVector2D(on and not his and -shared.mid2(1350) / d or 0, 0))
            end)
        end
        if n:find("^WBP_Mobile%a*_?Toast") or n:find("^WBP_Mobile_Message%a*Toast") then      -- a text message: whole in player 1's half, above the panel
            pcall(function() local d = shared.unit(); w:SetRenderTranslation(on and UE.FVector2D(-385 / d, -180 / d) or UE.FVector2D(0, 0)) end)
        end
        if n:find("^WBP_HUD_TalkTargetInfo_%d") then      -- how the talk is going: to the left, the news come up beside it
            pcall(function() local d = shared.unit(); w:SetRenderTranslation(on and UE.FVector2D(-430 / d, 0) or UE.FVector2D(0, 0)) end)
        end
        if n == "BW_WBP_ActivityFeed" then      -- player 1's list of news
            pcall(function() local d = shared.unit(); w:SetRenderTranslation(UE.FVector2D(on and -shared.mid2(1280) / d or 0, 0)) end)
        end
        if n == "WBP_AlertMessageList" then      -- somebody wrote to player 1: between their panel and the middle
            pcall(function() local d = shared.unit(); w:SetRenderTranslation(on and UE.FVector2D(-335 / d, -8 / d) or UE.FVector2D(0, 0)) end)
        end
        if n:find("^WBP_ToastMessage_Region_C") then      -- "Current Region": player 1 walked in there
            pcall(function() local d = shared.unit(); w:SetRenderTranslation(on and UE.FVector2D(-shared.quarter() / d, 0) or UE.FVector2D(0, 0)) end)
            if on and not shared.regiontold then shared.regiontold = true; say("region message " .. n) end
        end
        if n:find("^WBP_Common_OverHeadAlert_C") then      -- "New Urge": the middle of player 1's half, below the news
            pcall(function() local d = shared.unit(); w:SetRenderTranslation(on and UE.FVector2D(-shared.quarter() / d, 40 / d) or UE.FVector2D(0, 0)) end)
        end
        if n:find("^WBP_ToastMessage_C") then      -- warnings: below the clock instead of over it
            pcall(function() w:SetRenderTranslation(UE.FVector2D(0, on and 60 / shared.unit() or 0)) end)
        end
        if n:find("^WBP_CatOperator_v2_C") then      -- the card about a Zoi: on the half of whoever opened it
            pcall(function() local d = shared.unit(); w:SetRenderTranslation(UE.FVector2D(on and not shared.card and -shared.mid2(1280) / d or 0, on and -196 / d or 0)) end)      -- and above the panels
        end
        if n == "WBP_Minimap" and (on or shared.squared) then try("square map", function() shared.square(w, on) end) end
        shared.crossed = shared.crossed or {}
        if on and time > 6 and not shared.crossed[n] then      -- to find out: what lies across both halves?
            pcall(function()
                local g = w:GetCachedGeometry(); local z = UE.USlateBlueprintLibrary.GetLocalSize(g)
                if not w:IsVisible() or z.X < 60 or z.Y < 20 then return end
                local d = shared.unit()
                local px, vp = UE.FVector2D(0, 0), UE.FVector2D(0, 0)
                local a, b = UE.USlateBlueprintLibrary.LocalToViewport(world, g, UE.FVector2D(0, 0), px, vp)
                local o = type(b) == "userdata" and b or vp
                local l, t = o.X * d, o.Y * d
                if z.X * d < 2000 and l < 1240 and l + z.X * d > 1320 and t > 0 and t < 1300 then shared.crossed[n] = true; say(string.format("across both halves: %s at %.0f,%.0f size %.0fx%.0f", n, l, t, z.X * d, z.Y * d)) end
            end)
        end
        if on and not shared.corner and time > 6 then
            pcall(function()
                local px, vp = UE.FVector2D(0, 0), UE.FVector2D(0, 0)
                local a, b = UE.USlateBlueprintLibrary.LocalToViewport(world, w:GetCachedGeometry(), UE.FVector2D(0, 0), px, vp)
                local o = type(b) == "userdata" and b or vp
                local z = UE.USlateBlueprintLibrary.GetLocalSize(w:GetCachedGeometry())
                if w:IsVisible() and z.X > 0 and z.X < 500 and o.X < 60 and o.Y < 70 then say(string.format("corner piece %s at %.0f,%.0f size %.0fx%.0f", n, o.X, o.Y, z.X, z.Y)) end
            end)
        end
        if HIDE[n] and on then
            pcall(function()
                if not hidden[n] then hidden[n] = { w:GetVisibility() } end
                if n == "WBP_ActionQueue" then shared.icons = icons(w) end
                w:SetVisibility(2)
            end)
        elseif HIDE[n] and hidden[n] then
            pcall(function() w:SetVisibility(hidden[n][1]) end)
        end
    end
    if on and time > 6 then shared.corner = true end
    if not on then
        shared.slide(false)
        if shared.marks then try("circles back", function() shared.circles(false) end) end
        if shared.guide then try("button list back", function() shared.guidefit(false) end) end
        try("calm back", function() shared.calm(false) end); shared.mid, shared.area = nil, nil
        try("aim back", function() shared.aim(false) end); shared.dot = nil
        moved, hidden = {}, {}
        if shared.mapcopy then pcall(function() shared.mapcopy:RemoveFromParent() end) end
        shared.mapcopy, shared.mapfrom, shared.faces, shared.facefor, marks = nil, nil, nil, nil, {}
    end
end

-- player 2's unseen body: the game furnishes the house where player 1 is and the one where this body stands, so it goes along with player 2's Zoi
function shared.spare()
    try("spare body", function()
        local b, home = pc2:K2_GetPawn(), find(two) or not (shared.stood and two) and find(one)      -- while player 1 travels the game puts player 2's Zoi away for a moment: then it stays where it stood
        if not home then return end
        -- After a save is loaded the game gives player 2 its own kind of controller, which is made for player 1 only: it crashes the game
        -- when it gets a body or loses one. So nobody is ever given one here; without it the camera and shared.empty() do the work.
        if not b then return end
        local at, l = home:K2_GetActorLocation(), b:K2_GetActorLocation()
        -- only ever moved, never taken away for a new one: parting a controller from its body can crash the game. shared.empty() furnishes the place.
        if (at.X - l.X) ^ 2 + (at.Y - l.Y) ^ 2 > 500 ^ 2 or math.abs(at.Z - l.Z) > 400 then
            b:SetActorEnableCollision(false); b:SetActorHiddenInGame(true); b:K2_SetActorLocation(UE.FVector(at.X, at.Y, at.Z + 50), false, nil, true)
        end
    end)
end
-- Two pictures and an AI that thinks for every Zoi are too much at once: Smart Zoi's autonomy is off while player 2 is in, and as the player had it afterwards.
-- The game's own command stops the AI but also writes the settings file; the file gets the player's value back at once, so nothing stays switched off
-- should the game end suddenly.
function shared.smartkeep()
    if not shared.smartfile or time < shared.smartfile then return end
    shared.smartfile = nil
    shared.writefile()
end
function shared.writefile()
    if not shared.smartwas then return end
    local ok, e = shared.ownvalues(function() local u = UE.UGameUserSettings.GetGameUserSettings(); u.SmartZoiAutonomyActive = shared.smartwas; u:SaveSettings(); u.SmartZoiAutonomyActive = 0 end)
    say("settings file keeps the player's own value: " .. tostring(ok) .. " " .. tostring(e or ""))
end
function shared.smart(coop)
    try("smart zoi", function()
        local u = UE.UGameUserSettings.GetGameUserSettings()
        local function put(v) inzoi.cli.execute("settings.set option=SmartZoiAutonomy value=" .. v) end
        if coop then
            if u.SmartZoiAutonomyActive ~= 0 then
                shared.smartwas = u.SmartZoiAutonomyActive; put(0)
                shared.smartfile = time + 2      -- the game writes the file a moment later
                say("Smart Zoi autonomy off for two players")
            end
        elseif shared.smartwas ~= nil then
            put(shared.smartwas); shared.smartwas = nil; say("Smart Zoi autonomy back as it was")
        end
    end)
end
-- a plain engine controller for player 2: the game's own kind crashes when it is taken down (going to the main menu)
function shared.seat(w)
    return try("player 2", function()
        local there = G.GetPlayerController(w, 1)
        if there then return there end
        local mode = G.GetGameMode(w)
        local was, body = mode.PlayerControllerClass, mode.DefaultPawnClass
        pcall(function() mode.PlayerControllerClass = UE.APlayerController end)
        pcall(function() mode.DefaultPawnClass = UE.ADefaultPawn end)
        local ok, new = pcall(function() return G.CreatePlayer(w, 1, true) end)
        pcall(function() mode.PlayerControllerClass = was end)
        pcall(function() mode.DefaultPawnClass = body end)
        if not ok then error(new) end
        return new
    end)
end
-- controllers that are plugged in (the keyboard counts as one thing of its own)
function shared.pads()
    local n = 0
    pcall(function() local l = UE.TArray(UE.FInputDeviceId); UE.UInputDeviceLibrary.GetAllConnectedInputDevices(l); n = l:Length() - 1 end)
    return n
end
-- Player 2 is in when they press Menu, not before. Their controller only reaches us once the game has a second player: one without a picture
-- waits for that button. Nothing is drawn or loaded for them, and with a single controller there is none at all.
function shared.invite()
    local w = shared.zoi and shared.zoi:GetWorld()
    if not w then return end
    if shared.nogo then return end
    if shared.here == nil then      -- after another save was loaded: whoever played before still does
        -- loading a save starts this mod anew, but the engine keeps the side-by-side setting that only joining sets
        local ok, on = pcall(function() return UE.UGameMapsSettings.GetGameMapsSettings().TwoPlayerSplitscreenLayout == 1 end)
        shared.here = ok and on and shared.pads() > 1
        if shared.here then say("player 2 was in before"); return end
    end
    if not shared.waits then
        if time < (shared.padsat or 0) then return end
        shared.padsat = time + 2
        if #family < 2 or shared.pads() < 2 then return end
        shared.checkup()
        if shared.nogo then return end
        G.SetForceDisableSplitscreen(w, true)
        shared.waits = shared.seat(w)
        if not shared.waits then return end
        pcall(function() shared.waits.bEnableStreamingSource = false end)
        shared.asking = time + 20; shared.paint(false); say("waiting for player 2's Menu button")
    end
    if shared.asking then if time > shared.asking then shared.asking = nil end; shared.paint(false) end      -- again and again: the page may not be there yet
end
function shared.knock()      -- every picture, so that no press is lost
    local ok, hit = pcall(function() return shared.waits:WasInputKeyJustPressed(key("Gamepad_Special_Right")) end)
    if not ok then shared.waits = nil elseif hit then shared.here, shared.waits, shared.asking = true, nil, nil; shared.quick = true; say("player 2 wants in") end
end
local function join()
    shared.checkup()
    if shared.nogo then return end
    world = shared.zoi and try("world", function() return shared.zoi:GetWorld() end)
    if not world then return end
    local id = two and two ~= one and two or nextzoi(one)
    two = nil
    if not id then refused = true; shared.smart(false); say("nobody free for player 2"); return end
    try("side by side", function() UE.UGameMapsSettings.GetGameMapsSettings().TwoPlayerSplitscreenLayout = 1 end)
    pc2 = shared.seat(world)
    pcall(function() pc2.bEnableStreamingSource = true end)
    pcall(function() say("player 2's controller is " .. pc2:GetClass():GetName() .. ", player 1's " .. G.GetPlayerController(world, 0):GetClass():GetName() .. ", body " .. tostring(pc2:K2_GetPawn() and pc2:K2_GetPawn():GetClass():GetName())) end)
    if not pc2 then return end
    take(id)
    try("two pictures", function() G.SetForceDisableSplitscreen(world, false) end)
    local at = (find(one) or shared.zoi):K2_GetActorLocation()
    shared.spare()
    cam = try("camera", function() return world:SpawnActor(UE.ACameraActor, UE.FTransform(UE.FRotator(pitch, yaw, 0):ToQuat(), UE.FVector(at.X, at.Y, at.Z + 400))) end)
    try("lens", function() cam.CameraComponent.bConstrainAspectRatio = false; cam.CameraComponent:SetFieldOfView(60) end)
    try("look through", function() pc2:SetViewTargetWithBlend(cam, 0) end)
    try("settings file", shared.writefile)      -- back from a menu: the settings page may have written our temporary values
    plain_picture(true)
    shared.quick = nil; shared.intime = time; say("player 2 is in")
    shared.smart(true)
end
local function leave(why)
    if why == "the mod is unloaded" then shared.smart(false) end      -- player 2 is back after a menu turn or a loading screen: it stays off for that long
    -- another save is loading: the old world went away with everything in it, only our own notes are left to drop
    local gone = cam and not pcall(function() return cam:K2_GetActorLocation().X end)
    if gone then
        say("player 2 leaves, the world is gone: " .. why)
        shared.paint(false); pcall(plain_picture, false)
        shared.ball, shared.stop, shared.part, shared.card, shared.lists = nil, nil, nil, nil, nil; shared.mid, shared.calmed, shared.area, shared.info, shared.cat, shared.marks, shared.people = nil, nil, nil, nil, nil, nil, nil
        if shared.item then pcall(function() shared.item.w:SetRenderTranslation(UE.FVector2D(0, 0)) end); shared.item = nil end
        moved, shared.lost = {}, true
        shared.signs = nil
        if shared.forget then shared.forget() end
        shared.dot, shared.mapcopy, shared.mapfrom, shared.faces, shared.facefor, shared.corner, shared.openat = nil, nil, nil, nil, nil, nil, nil
        pc2, cam, world, body2, free, ready = nil, nil, nil, nil, nil, 0
        return
    end
    if shared.floors then try("floors back", function() shared.floors(false) end) end
    if pc2 then
        say("player 2 leaves: " .. why)
        ask("alone", function() end)
        if body2 then mark(body2, false) end
        shared.paint(false)
        try("windows back", function() windows(false) end)
        plain_picture(false)
        try("one picture", function() G.SetForceDisableSplitscreen(world, true) end)
    end
    -- nothing of ours stays behind in the world
    if shared.lit then try("lights off", shared.dark) end
    if cam then local old = cam; try("camera away", function() old:K2_DestroyActor() end) end
    shared.soften()
    if shared.ball then local old = shared.ball; try("ball away", function() old:K2_DestroyActor() end) end
    shared.ball, shared.stop, shared.part = nil, nil, nil
    shared.card = nil
    pc2, cam, world, body2, free, ready = nil, nil, nil, nil, nil, 0
end

function shared.goodbye()
    try("side by side", function() UE.UGameMapsSettings.GetGameMapsSettings().TwoPlayerSplitscreenLayout = 0 end)
    leave("they held View"); shared.smart(false); shared.quick = true
end

-- player 2's panel: this side decides everything, the page in ui/Couch only draws it
shared.names = {}
local names = shared.names
local thing, menu
local who = {}            -- what the panel shows, per Zoi
local function about(id) who[id] = who[id] or { needs = {}, mood = "", doing = "", bag = "", queue = {}, sent = {} }; return who[id] end
local NEEDS = { { "Hunger", "Hunger" }, { "Cleanliness", "Hygiene" }, { "Sleep", "Sleep" }, { "Toilet", "Bathroom" }, { "Fun", "Fun" }, { "Society", "Social" }, { "Admit", "Recognition" }, { "Energy", "Energy" } }
local ROWS = 9
local function q(v) return '"' .. tostring(v):gsub("[%z\1-\31]", " "):gsub("\\", "\\\\"):gsub('"', '\\"') .. '"' end
local function plain(v) return (v:gsub('\\"', '"'):gsub("\\\\", "\\")) end
local function panel(id)
    local w, n, u = about(id), {}, {}
    for _, x in ipairs(NEEDS) do if w.needs[x[1]] then n[#n + 1] = "[" .. q(x[2]) .. "," .. w.needs[x[1]] .. "]" end end
    if w.bag ~= "" then u[1] = q(w.bag .. " " .. w.doing) end
    for _, x in ipairs(w.queue) do u[#u + 1] = q(x) end
    local f = {}
    for k, x in ipairs(w.moods or {}) do if k <= 5 then f[k] = "[" .. q(x.name) .. "," .. q(x.rest < 1e17 and shared.left(x.rest) or "") .. "," .. q(x.kind) .. "]" end end
    return '{"free":' .. tostring(w.free == true) .. ',"hope":' .. q(w.hope or "") .. ',"moods":[' .. table.concat(f, ",") .. '],"name":' .. q(names[id] or "") .. ',"mood":' .. q(w.mood) .. ',"doing":' .. q(w.doing) .. ',"needs":[' .. table.concat(n, ",") .. '],"queue":[' .. table.concat(u, ",") .. "]}"
end
local function paint(on)
    if not one then return end
    local o = { '{"on":' .. tostring(on) .. ',"join":' .. tostring(not on and shared.asking ~= nil) .. ',"undo":' .. tostring(shared.building == true) .. ',"flip":' .. (shared.flip or 0) }
    if shared.notice then
        o[#o + 1] = '"news":{"stuck":' .. tostring(shared.notice.stuck == true) .. ',"text":' .. q(shared.notice.text) .. ',"report":' .. q(game.report) .. ',"version":' .. q(shared.gamebuild or "unknown") .. "}"
    end
    if on then
        o[#o + 1] = '"yback":' .. tostring(shared.p1menu == true) .. ',"phone":' .. tostring(shared.phone == true) .. ',"card":' .. tostring(shared.card ~= nil) .. ',"left":' .. panel(one) .. ',"right":' .. panel(two) .. ',"aim":' .. tostring(free ~= nil) .. ',"place":' .. q(shared.places and shared.places[two] or "") .. ',"place1":' .. q(shared.places and shared.places[one] or "") .. ',"map1":' .. tostring(MAP2) .. ',"map2":' .. tostring(MAP2 and not shared.nomap)
        local gone = false      -- their Zoi is inside a place nobody can look into: say so instead of showing an empty street
        pcall(function()
            shared.unseen = body2.bHidden and (shared.unseen or time) or nil      -- since when
            if not free and shared.inside(two) then gone = about(two).doing:lower() elseif not free and shared.unseen and time > shared.unseen + 0.8 then gone = "on the way" end
        end)
        if gone then o[#o + 1] = '"gone":' .. q((names[two] or "") .. " is " .. gone) .. ',"in":' .. tostring(shared.inside(two) == true)
        elseif thing then o[#o + 1] = '"target":' .. q(thing.name) end
        local keys
        if menu then
            local rows = menu.wheel and #menu.rows or ROWS      -- the wheel always shows all of it
            local first = math.max(1, math.min(menu.at - rows // 2, #menu.rows - rows + 1))
            local t = {}
            for k = first, math.min(#menu.rows, first + rows - 1) do t[#t + 1] = q(menu.rows[k].name) end
            local count = #menu.rows == 0 and (menu.wait and "One moment..." or "Nothing to do here") or menu.at .. " of " .. #menu.rows
            o[#o + 1] = '"menu":{"title":' .. q(menu.title) .. ',"wheel":' .. tostring(menu.wheel == true) .. ',"at":' .. menu.at - first .. ',"count":' .. q(count) .. ',"rows":[' .. table.concat(t, ",") .. "]}"
            keys = '["A","Choose"],["B","Back"]'
        else
            keys = '["A","Actions"],["X","Cancel action"],["Y","My Zoi"],["▼","Personal actions"],["▲","Phone"],["◄ ►","Game speed"],["LB","Next Zoi"],["≡","Game menu"],["View","Hold to leave"],["LS","Hold for PlayStation/Xbox signs"]' .. (MAP2 and ',["View","Map"]' or "") .. (free and ',["RS","Back to my Zoi"]' or "")
        end
        o[#o + 1] = '"keys":[' .. keys .. "]"
    end
    inzoi.message.send_to_sim(one, "couch_draw", table.concat(o, ",") .. "}")   -- pages only hear the simulation side
end
shared.paint = paint
shared.titles = shared.titles or {}
local asked = {}
function shared.inside(id)      -- at school or at work, where nobody can look in: the game then shows a small button at the portrait
    for i, f in ipairs(family) do
        if f == id and shared.faces and shared.faces[i] then
            local ok, yes = pcall(function() local b = shared.faces[i].BW_WBP_RabbitHoleButton; return b:IsVisible() and b.BW_Button_RabbitHole:IsVisible() end)
            return ok and yes, shared.faces[i]
        end
    end
end
local function title(bag, id, target)      -- the game's own words for an action, else its id made readable
    if bag:find("RabbitHole") and id then      -- still walking there?
        if not shared.inside(id) then return "On the way" end
    end
    if bag:find("RabbitHole") then return bag:find("School") and "At school" or bag:find("Work") and "At work" or "Away" end      -- places nobody can look into
    if shared.titles[bag] then return shared.titles[bag] end
    if bag == "WalkToScheduleSite" or bag == "WalkToRabbitHole" then return "On the way" end
    if bag:find("Goto_LookAt", 1, true) then return "Coming closer" end
    if not asked[bag] and bag ~= "" then      -- once per action, then it is known
        asked[bag] = true
        ask("interaction.search limit=60 keyword=" .. bag, function(d)
            for b, name in (d or ""):gmatch('"interaction_bag_id":"([^"]*)","display_name":"([^"]*)"') do
                if b == bag and name ~= "" then
                    name = plain(name)
                    name = name:gsub("{[^}]*}'s ", ""):gsub(" ?%a* {[^}]*}", ""):gsub("{[^}]*}", "")
                    shared.titles[bag] = name
                end
            end
        end)
    end
    -- a step in between that the game itself has no words for: "Next_Food_Eat_Start" -> "Eat Food"
    local v = bag:gsub("^Co_", ""):gsub("^Use_", ""):gsub("^Next_", ""):gsub("^Coop_", ""):gsub("%d+", "")
    for _ = 1, 3 do v = v:gsub("_Start$", ""):gsub("_Sub$", ""):gsub("_End$", ""):gsub("_Loop$", ""):gsub("_CI$", ""):gsub("_NoPutDown$", ""):gsub("_School$", "") end
    v = v:gsub("_", " "):gsub("(%u)(%u%l)", "%1 %2"):gsub("(%l)(%u)", "%1 %2"):gsub("%s+", " ")
    for _, verb in ipairs({ "Eat", "Read", "Play", "Watch", "Drink", "Cook", "Wash", "Clean" }) do
        local front, back = v:match("^(.+) " .. verb .. "$"), v:match("^.+ " .. verb .. " (.+)$")
        if front and not back then return verb .. " " .. front end
    end
    return v
end
local function facts()
    shared.clock()
    ask("household.get_members entity_id=" .. one, function(d)
        shared.places = {}
        for part in (d or ""):gmatch('{[^{}]*"entity_id":%d+[^{}]*}') do
            local id, at = tonumber(part:match('"entity_id":(%d+)')), part:match('"current_site":"([^"]*)"')
            if id and at then shared.places[id] = plain(at) end
        end
    end)
    for _, id in ipairs({ one, two }) do
        local w = about(id)
        ask("stat.get_all entity_id=" .. id, function(d)
            if not d then return end
            for _, x in ipairs(NEEDS) do w.needs[x[1]] = tonumber(d:match('"' .. x[1] .. '":{[^}]-"pct":(%-?%d+)')) end
        end)
        ask("emotion.get_current entity_id=" .. id, function(d) if d then w.mood = d:match('"emotion_type":"([^"]*)"') or "" end end)
        shared.moods(id)
        for i, f in ipairs(family) do      -- the game shows a small switch beside a portrait only while that Zoi's free will is off; nothing else tells the truth
            if f == id and shared.faces and shared.faces[i] and time > (w.freeat or 0) then
                local ok, off = pcall(function() return shared.faces[i].BW_Button_AutonomyToggle:IsVisible() end)
                if ok then if w.free ~= (not off) then say("free will of " .. id .. " is " .. (off and "off" or "on")) end w.free = not off end
            end
        end
        ask("hope.list entity_id=" .. id, function(d)
            local soon
            for e in (d or ""):gmatch('"expire_ticks":(%d+)') do e = tonumber(e); if not soon or e < soon then soon = e end end
            w.hope = soon and shared.left(soon - shared.now()) or ""
        end)
        ask("interaction.get_queue entity_id=" .. id, function(d)
            if not d then return end
            w.bag = d:match('"interaction_bag_id":"([^"]*)"') or ""
            w.doing = w.bag ~= "" and title(w.bag, id, tonumber(d:match('"target_entity_id":(%d+)'))) or ""
            local n = tonumber(d:match('"queue_count":(%d+)')) or 0
            w.waiting = n
            if w.bag == "" or w.bag:find("^Self_Idle") then w.playing = false end
            while #w.sent > n do table.remove(w.sent, 1); w.playing = true end
            w.queue = {}
            local seen = id == one and shared.icons or {}
            for k = 1, math.min(n, 7) do w.queue[k] = id == one and (seen[#seen - n + k] or "") or w.sent[#w.sent - n + k] or "" end
        end)
    end
end
-- Only things this Zoi can do something with are offered (not the doormat next to the sofa). The answer is kept for a while; things not asked about yet are asked, nearest first.
local use = {}
-- What a player picks goes before what the Zoi began out of free will; what a player picked earlier is finished first.
function shared.order(bag, target, name)
    local w, id = about(two), two
    local own = w.playing or #w.sent > 0 or (w.waiting or 0) > 0 or w.bag == "" or w.bag:find("RabbitHole") or w.bag:find("^WalkTo")
    w.sent[#w.sent + 1] = bag .. " " .. name
    shared.ordered = { bag = bag, at = time }
    ask("interaction.execute entity_id=" .. id .. " interaction_bag_id=" .. bag .. " target_entity_id=" .. target, function()
        if not own then say("instead of " .. w.bag); ask("interaction.cancel entity_id=" .. id) end
    end)
end
local function usable(id)
    local k = two .. ":" .. id
    local u = use[k]
    if u and time < u.till then return u.on end
    if not (u and u.asked and time < u.asked + 2) then
        u = u or {}; use[k] = u; u.asked, u.till = time, 0
        ask("interaction.list_available entity_id=" .. two .. " target_entity_id=" .. id, function(d)
            u.on = (d or ""):find('"enabled":true', 1, true) ~= nil; u.till = time + 15; u.asked = nil
        end)
    end
    return u.on
end
-- the people around player 2's Zoi who are not family: number, name and place
shared.folk, shared.who = {}, {}
function shared.meet()
    local me = two
    ask("people", function(d)
        if two ~= me then return end
        local t = {}
        for id, x, y, z in (d or ""):gmatch("(%d+),(%-?%d+),(%-?%d+),(%-?%d+)") do
            id = tonumber(id)
            local own = false
            for _, f in ipairs(family) do own = own or f == id end
            if not own then
                if shared.who[id] == nil then
                    shared.who[id] = false      -- no name yet, or none at all: nobody to talk to
                    ask("entity.get_info entity_id=" .. id, function(i) shared.who[id] = (i or ""):match('"name":"([^"]+)"') or false end)
                end
                if shared.who[id] then t[#t + 1] = { id = id, name = plain(shared.who[id]), X = tonumber(x), Y = tonumber(y), Z = tonumber(z) } end
            end
        end
        shared.folk = t
        if #t ~= shared.folks then shared.folks = #t; say(#t .. " others around player 2" .. (t[1] and ", " .. t[1].name or "")) end
    end, me)
end
-- the closest thing or person under the circle
local function look()
    if not free then thing = { id = two, name = names[two] or "" }; return end
    local here = string.format(" radius=2 limit=10 center_x=%.0f center_y=%.0f center_z=%.0f", free.X, free.Y, free.Z)
    local best
    for _, id in ipairs(family) do
        local z = id ~= two and find(id)
        if z then pcall(function()
            local l = z:K2_GetActorLocation()
            local d = math.sqrt((l.X - free.X) ^ 2 + (l.Y - free.Y) ^ 2) / 100
            if d < 0.7 and (not best or d < best.d) and math.abs(l.Z - free.Z) < 200 then best = { id = id, name = names[id] or "", d = d } end
        end) end
    end
    for _, f in ipairs(shared.folk) do
        local d = math.sqrt((f.X - free.X) ^ 2 + (f.Y - free.Y) ^ 2) / 100
        if d < 0.9 and (not best or d < best.d) and math.abs(f.Z - free.Z) < 200 then best = { id = f.id, name = f.name, d = d } end
    end
    if not best then
        local maybe, new = nil, 0
        local _, _, d = inzoi.cli.execute("entity.scan_objects" .. here)
        for id, name, dist in (d or ""):gmatch('"entity_id":(%d+),"name":"([^"]*)","floor_level":%-?%d+,"distance":([%d%.]+)') do
            if tonumber(id) ~= two and not name:find("Chandelier") and not name:find("Air Conditioner") then
                local on = usable(tonumber(id))
                local t = { id = tonumber(id), name = plain(name), d = tonumber(dist) }
                if on then best = t; break end
                if on == nil then maybe = maybe or t; new = new + 1; if new == 3 then break end end      -- at most three questions at a time
            end
        end
        best = best or maybe
    end
    thing = best
end
local open
-- the clock and the names the game uses
local now, feel, sites = 0, {}, {}
local function left(ticks) local h = ticks / 36e9; return h >= 24 and string.format("%.0f d", h / 24) or h >= 1 and string.format("%.0f hr", h) or string.format("%.0f min", math.max(1, h * 60)) end
local function words(id) return (id:gsub("^Hope_", ""):gsub("^%a+_", ""):gsub("_", " "):gsub("(%l)(%u)", "%1 %2")) end
local function here(line, f)      -- commands that only answer on the picture side
    local ok, msg, data = inzoi.cli.execute(line)
    if ok then f(data or msg) elseif shared.heretold ~= line then shared.heretold = line; say(line .. " said no: " .. tostring(msg)) end
end
local function clock()
    here("environment.get_time", function(d)
        local h, m, day = (d or ""):match('"hour":(%d+),"minute":(%d+),"day":(%d+)')
        if h then now = (day * 24 + h + m / 60) * 36e9 end
    end)
    if not next(feel) then
        ask("emotion.list_all", function(d)
            for id, kind, name in (d or ""):gmatch('"id":"([^"]*)","tendency":"([^"]*)".-"l10n":"([^"]*)"') do feel[id] = { name = plain(name), kind = kind } end
        end)
        here("world.get_loaded_sites", function(d) for id, name in (d or ""):gmatch('"id":"([^"]*)","l10n":"([^"]*)"') do sites[id] = plain(name) end end)
    end
end
local function moods(id)
    local w = about(id)
    ask("mood", function(d)
        if not d or now == 0 then return end
        local t = {}
        for b, e, forever, long, start in d:gmatch("([^|;]*)|([^|]*)|(%a+)|(%-?%d+)|%-?%d+|(%d+)") do
            local rest = forever == "true" and 1e18 or start + long - now
            local f = feel[e]
            if f and e ~= "Normal" and rest > 0 then t[#t + 1] = { name = f.name, kind = f.kind, rest = rest, why = words(b) } end
        end
        table.sort(t, function(x, y) return x.rest < y.rest end)
        w.moods = t
    end, id)
end
-- A big menu of the game's own, for one player: the picture becomes one, that player's controller drives the game, and their Zoi is the active one.
-- When the menu closes, controllers, Zois and halves go back. The game only listens to its first player, so the controllers are swapped for the while.
local QUIET = { ZoiInformation = true, Hud = true, InteractionMarkerCanvas = true, SpeechBubble = true, WaypointIndicator = true, ControlModePointer = true, UIFocusModePointer = true, UIRegionModePointer = true,
    ControllerControlGuide = true, ControlGuide = true, CatOperator = true, RelationshipEffect = true, HopeOverHeadAlert = true, DreamBubble = true, ActivityFeedNotification = true, GalleryAlertToast = true,
    CommonStartToast = true, SkillChange = true, RegionMessage = true, EventNotice = true, MobileCallAlert = true, SocialEventButton = true, TalkTargetButton = true, TalkTargetInfo = true, Tooltip = true,
    AlertMessage = true, CursorActorInfo = true, ScreenEffect = true, RadialMenu = true, GameMenu = true, Smartphone = true, Relationship = true, ObjectInteraction = true, Inventory = true, None = true, Invalid = true }
-- the game's modes that take the whole picture: the split pauses for these only. Everything else opens on top of it.
local FULL = { RefreshSiteSelect = true }
for n in ("BuildMode BuildCustomizeMode BuildProgression Build3DPrinter CharacterCustomization CostumeEditCategory CharacterMenu PhotoMode StudioEdit StudioVideoPlayer FacialCapture BodyTracking FreeCamera "
    .. "Map MapNavigator MapFamilySelect ScheduleEdit FamilyCalendar CitySelect CityMoveMainPopup FamilyMove FamilyMoveNewHouse FamilyEdit FamilyTree2 KarmaReport EnvironmentEdit SiteEdit HouseholdBiz "
    .. "Gallery LevelSequence VideoPlay RefreshSiteLoading Loading MainMenu ModManagement"):gmatch("%S+") do FULL[n] = true end
local SMALL = { Smartphone = true, GameMenu = true, Relationship = true, Inventory = true, CatOperator = true }      -- not full screen, but still "open" while it is somebody's turn
local function pads(first, always)      -- which controller drives player 1's half and the game's own menus
    try("controllers", function()
        local p = G.GetPlayerController(shared.zoi:GetWorld(), 0)
        if always or G.GetPlayerControllerID(p) ~= first then
            -- a controller that was inside a game menu keeps its cross for that menu, even after the menu is gone: back to normal play first, then swap
            local function normal() p:ChangeUIInputMode(INZOI.EB1UIInputMode.ControlMode, true) end
            if first == 0 then normal() end
            if G.GetPlayerControllerID(p) ~= first then G.SetPlayerControllerID(p, first) end
            if first == 0 then normal(); UE.UWidgetBlueprintLibrary.SetFocusToGameViewport() end
            say("controller " .. first + 1 .. " drives the game")
        end
    end)
end
local function big()      -- the game's big menu that is open now, or nil
    local found, small, full
    here("ui.list_windows", function(d)
        shared.drama = (tonumber(d:match('"popup_count":(%d+)')) or 0) > 0 or d:find('"DramaPopup"', 1, true) ~= nil or d:find('"HouseholdBizClose"', 1, true) ~= nil      -- the closing report of a shop, gone by itself; or a card in the middle that both players can answer
        shared.pointer = d:find('"ControlModePointer"', 1, true) ~= nil      -- free play or placing, no menu in hand
        for t, layer in d:gmatch('"ui_type":"([^"]*)","layer":"([^"]*)"') do      -- the game says itself which pages cover the screen; the list above has those it calls something else
            if (layer == "FullScreen" or layer == "Content_FullScreen" and t ~= "HouseholdBizClose" and not t:find("Card")) and not FULL[t] and not QUIET[t] and not SMALL[t] and not t:find("Popup") then FULL[t] = true; say("a page over the whole screen: " .. t) end
        end
        for t in d:gmatch('"ui_type":"([^"]*)"') do
            if FULL[t] then full = t end
            if not QUIET[t] then found = found or t elseif SMALL[t] then small = small or t end
        end
    end)
    if not found and not small and shared.turn then      -- these are parts of the normal screen, not windows
        here("ui.get_tree", function(d)
            if d:find("WBP_HUD_RelationshipList/BW_Button_Close", 1, true) then small = "People" elseif d:find("WBP_Bag/BW_Button_Close", 1, true) then small = "Bag" end
        end)
    end
    shared.small = small
    shared.inlist = full == "BuildMode" and not shared.pointer
    local building = full == "BuildMode" and shared.pointer
    if building ~= shared.building then shared.building = building; paint(pc2 ~= nil and not shared.turn) end
    return found, small, full
end
-- The online gallery is a web page over the whole screen that a controller can open but not close: B closes it, on either controller.
function shared.gallery()
    if not INZOI.UB1CoCanvastownWidget.IsAnyPresenting() then shared.galleryon = nil; return end
    if not shared.galleryon then shared.galleryon = time end
    if shared.galleryon ~= true and time > shared.galleryon + 1 then      -- the page takes every button: give the controllers back to the game once
        shared.galleryon = true
        UE.UWidgetBlueprintLibrary.SetFocusToGameViewport(); say("gallery page open")
    end
    local w = shared.zoi:GetWorld()
    local hit
    for i = 0, 1 do
        local p = G.GetPlayerController(w, i)
        if p and p:WasInputKeyJustPressed(key("Gamepad_FaceButton_Right")) then hit = true end
    end
    if not hit then return end
    local all = UE.TArray(UE.UUserWidget)
    UE.UWidgetBlueprintLibrary.GetAllWidgetsOfClass(w, all, UE.UUserWidget, false)
    for i = 1, all:Length() do
        local r = all:Get(i)
        if r:GetName():find("^B1CoCanvastownFullScreenWidget") and r:IsVisible() then say("B closes the gallery page"); r:HandleCloseRequested() end
    end
end
-- B on the phone: some apps (the business one) ignore it on their first page. If B changed nothing there, their own back button is pressed.
function shared.phoneback()
    if shared.small ~= "Smartphone" then shared.page, shared.bat = nil, nil; return end
    local function page()
        local t, back
        here("ui.get_tree", function(d)
            t = {}
            for r in d:gmatch('"ref":"([^"]*WBP_MobileMode_C[^"]*)"') do t[#t + 1] = r; if r:find("WBP_Mobile_AppScreen/", 1, true) and r:find("BW_Button_Close$") then back = r end end
            t = table.concat(t, " ")
        end)
        return t, back
    end
    if shared.bat then
        if time < shared.bat then return end
        shared.bat = nil
        local t, back = page()
        if back and t == shared.page then say("B did nothing on the phone, going back"); here("ui.click force=true ref=" .. back, function() end) end
        shared.page, shared.pagenext = nil, 0
    elseif time > (shared.pagenext or 0) then shared.pagenext = time + 0.4; shared.page = page() end
    local ok, b = pcall(function() return G.GetPlayerController(shared.zoi:GetWorld(), 0):WasInputKeyJustPressed(key("Gamepad_FaceButton_Right")) end)
    if ok and b and shared.page then shared.bat = time + 0.6 end
end
-- the game's menus expect the controller that drives them on its root window; a swapped one is still on whatever button it touched last
local function toroot(only)
    try("root focus", function()
        local w = shared.zoi:GetWorld()
        local p, all = G.GetPlayerController(w, 0), UE.TArray(UE.UUserWidget)
        UE.UWidgetBlueprintLibrary.GetAllWidgetsOfClass(w, all, UE.UUserWidget, false)
        for i = 1, all:Length() do
            local r = all:Get(i)
            if r:GetName():find("^B1RootWidget") then shared.root = r; if not only then r:SetUserFocus(p) end; return end
        end
        say("no root window")
    end)
end
-- The game's menus partly look at the first controller slot, partly at the controller that pressed. While player 2 drives, both stay on the same button:
-- whichever of the two moved last is copied to the other.
local function leaf(p)      -- the exact piece this controller is on
    local at = shared.root
    for _ = 1, 60 do
        if at:HasUserFocus(p) then return at end
        if not at:HasUserFocusedDescendants(p) then return nil end
        local next
        local function look(c) if not next and c and (c:HasUserFocus(p) or c:HasUserFocusedDescendants(p)) then next = c end end
        if at.WidgetTree then look(at.WidgetTree.RootWidget) end
        if not next and at.GetDisplayedEntryWidgets then local l = at:GetDisplayedEntryWidgets(); for i = 1, l:Length() do look(l:Get(i)) end end
        if not next and at.GetAllEntries then local l = at:GetAllEntries(); for i = 1, l:Length() do look(l:Get(i)) end end      -- recipes and the like
        if not next and at.GetChildrenCount then for i = 0, at:GetChildrenCount() - 1 do look(at:GetChildAt(i)) end end
        if not next then return at ~= shared.root and at or nil end      -- a text box keeps the focus on an inner part of its own
        at = next
    end
end
function shared.follow()
    if not shared.root or shared.clicking then return end
    local ok, e = pcall(function()
        local w = shared.zoi:GetWorld()
        local mine, slot = G.GetPlayerController(w, 0), G.GetPlayerController(w, 1)
        if not slot then return end
        local m, s = leaf(mine), leaf(slot)
        if m == s then shared.on = m; return end
        if not s and m and m == shared.on and m ~= shared.root then      -- the game let go of the menu (an item is in the hand now): so does controller 2
            UE.UWidgetBlueprintLibrary.SetFocusToGameViewport(); shared.on = nil; say("follow: menu let go"); return
        end
        local to = s and s ~= shared.on and s or m or s      -- the first slot moved: take that; else controller 2 moved
        if to then
            if to ~= m then to:SetUserFocus(mine) end
            if to ~= s then to:SetUserFocus(slot) end
            if shared.on ~= to then say("follow " .. to:GetName() .. (to == s and " (slot)" or "")) end
            shared.on = to
        end
    end)
    if not ok and shared.followerr ~= e then shared.followerr = e; say("follow FAILED " .. tostring(e)) end
end
-- In build mode the game turns A into a mouse click, and the mouse always belongs to the first controller. While player 2 builds that is not the
-- game's own player, so the click got lost: on letting go of A the first place goes back to the game for a moment, just for its click at the pointer.
-- After that click the game believes in a mouse, and coming back to the controller it lets go of what was picked - except in the state it is in after an item
-- from the list was in hand. So before a pick in the normal state (Default) the mod takes the first piece of furniture of the list in hand and drops it again.
-- shared.clicking = the steps still to do: each one runs once its time has come and returns the seconds until the next.
local function force(ref) here("ui.click ref=" .. ref .. " force=true", function() end) end
function shared.ready(c, p, tries)
    c.wait = true
    here("ui.get_tree", function(t)
        c.wait = nil; c.at = time
        local item = t:match('"ref":"([^"]-BW_TileView_Object/[^"/]-Entry[^"/]-/BW_Button_Click)"')
        local tab = t:match('"ref":"([^"]-WBP_Build_List_Furniture/Button_Home)"')
        if item then
            local M = INZOI.EB1UIInputMode
            table.insert(c, 1, function() p:ChangeUIInputMode(M.ControlMode, true); return 0.12 end)
            table.insert(c, 1, function() p:ChangeUIInputMode(M.UIFocusMode, true); return 0.12 end)
            table.insert(c, 1, function() force(item); return 0.15 end)
        elseif tab and tries > 0 then
            table.insert(c, 1, function() shared.ready(c, p, tries - 1); return 0 end)
            table.insert(c, 1, function() force(tab); return 0.4 end)
        else say("no list item to get ready with") end
    end)
end
-- Putting down what is in hand: the game takes only a real A of the first controller for that, so the mod does it with the game's own build commands, which
-- cost the same and can be undone. What is in hand shows in the list of the house; the menu mode puts it back; the difference is what to place.
-- The commands do not keep to the rules, so nothing is placed while the game shows its red warning.
local function things(d)
    local all = {}
    for id, tid, floor, x, y, z, yaw in d:gmatch('"entity_id":(%d+),"table_id":"([^"]*)","floor_level":(%-?%d+),"location":{"x":([%d%.%-]+),"y":([%d%.%-]+),"z":([%d%.%-]+)},"yaw":([%d%.%-]+)') do
        all[id] = { tid = tid, floor = floor, x = x, y = y, z = z, yaw = yaw }
    end
    return all
end
local function colours(id)      -- of every part, as one text to compare
    local all = {}
    here("build.get_customize_info entity_id=" .. id, function(d)
        for cr, cg, cb in d:gmatch('"color":{"r":([%d%.]+),"g":([%d%.]+),"b":([%d%.]+)') do
            all[#all + 1] = string.format("#%02X%02X%02X", math.floor(cr * 255 + 0.5), math.floor(cg * 255 + 0.5), math.floor(cb * 255 + 0.5))
        end
    end)
    return all, table.concat(all, " ")
end
-- A new thing in hand. A duplicate must look like its original: the game's own copy command keeps the colours, also after undo and redo, but only for things that
-- stand free. On a wall it is placed new and painted.
local function buy(o, parts, look, rest, spot)
    local like
    if look ~= "" then
        for id, r in pairs(rest) do
            if r.tid == o.tid then local _, l = colours(id); if l == look then like = like or id; if r.floor == o.floor and r.z == o.z then like = id; break end end end
        end
    end
    here("building.place_object object_table_id=" .. o.tid .. " x=" .. o.x .. " y=" .. o.y .. " z=" .. o.z .. spot, function(a)
        a = tostring(a)
        say("placed " .. o.tid .. " " .. a:sub(1, 60))
        local id = a:match('"entity_id":(%d+)')
        if not like or not id then return end
        if a:find('"placement_kind":"free"', 1, true) then
            local r = rest[like]
            here("building.undo", function() end)
            here(string.format("building.copy_object entity_id=%s offset_x=%.2f offset_y=%.2f offset_z=%.2f yaw=%.2f floor_delta=%d", like, o.x - r.x, o.y - r.y, o.z - r.z, o.yaw - r.yaw, o.floor - r.floor),
                function(b) say("as a copy of " .. like .. " " .. tostring(b):sub(1, 40)) end)
        else
            for k, v in ipairs(parts) do here("build.set_color entity_id=" .. id .. " color=" .. v .. " part_index=" .. k - 1, function() end) end
        end
    end)
end
-- With LB held the game puts another one of the same in hand. The mod does it with the game's own Duplicate on what was just put down: found on the screen by its place,
-- and only kept when it is really the same kind.
function shared.again(c, p, o)
    local M, spot = INZOI.EB1UIInputMode, nil
    c.start = time
    c[#c + 1] = function()
        c.wait = true
        here("build.scan_objects limit=0", function(d)
            c.wait = nil; c.at = time
            local best = 30
            for tid, x, y, z, wx, wy, wz in d:gmatch('"table_id":"([^"]*)","floor_level":%-?%d+,"location":{"x":([%d%.%-]+),"y":([%d%.%-]+),"z":([%d%.%-]+)},"yaw":[%d%.%-]+,"world_location":{"x":([%d%.%-]+),"y":([%d%.%-]+),"z":([%d%.%-]+)}') do
                local far = math.abs(x - o.x) + math.abs(y - o.y) + math.abs(z - o.z)
                if tid == o.tid and far < best then best, spot = far, UE.FVector(tonumber(wx), tonumber(wy), tonumber(wz) + 3) end
            end
            local v = UE.FVector2D(0, 0)
            local ok, a, b = pcall(function() return p:ProjectWorldLocationToScreen(spot, v, false) end)
            if type(b) == "userdata" then v = b end
            if not spot or not ok or v.X <= 0 or v.Y <= 0 then say("again: not found " .. tostring(a)); while #c > 0 do table.remove(c) end; G.SetPlayerControllerID(p, 1); return end
            spot = v
            shared.ready(c, p, 2)
        end)
        return 0
    end
    c[#c + 1] = function() G.SetPlayerControllerID(p, 0); p:ChangeUIInputMode(M.CursorMode, true); return 0.1 end
    c[#c + 1] = function() p:SetMouseLocation(math.floor(spot.X), math.floor(spot.Y)); return 0.05 end
    c[#c + 1] = function() here("ui.click x=" .. math.floor(spot.X) .. " y=" .. math.floor(spot.Y), function() end); return 0.15 end
    c[#c + 1] = function()
        c.wait = true
        here("ui.get_tree", function(t)
            c.wait = nil; c.at = time + 0.2
            local ref = t:match('"ref":"([^"]*WBP_Build_Menu_v2/Button_Copy)"')
            if ref then force(ref) else say("again: no Duplicate") end
        end)
        return 0.2
    end
    c[#c + 1] = function() p:ChangeUIInputMode(M.ControlMode, true); return 0.1 end
    c[#c + 1] = function()
        G.SetPlayerControllerID(p, 1)
        here("build.scan_objects limit=0", function(d)
            local last, tid = 0, ""
            for id, x in pairs(things(d)) do if tonumber(id) > last then last, tid = tonumber(id), x.tid end end
            say("again: " .. tid .. " in hand")
            if tid ~= o.tid then p:ChangeUIInputMode(M.UIFocusMode, true); p:ChangeUIInputMode(M.ControlMode, true) end
        end)
        return 0
    end
end
function shared.place(c, p)
    local M, held = INZOI.EB1UIInputMode
    local parts, look = {}, ""
    c.wait = true
    here("ui.get_tree", function(t)
        local _, lines = (t:match('BuildModeToolbar[^%[]-"layer".-"nodes":%[(.-){"role":"button"') or ""):gsub('"role":"text"', "")
        if lines < 5 then c.wait = nil; c.at = time; return end      -- empty hands: a normal click. With something in hand the game shows six lines of help
        while #c > 0 do table.remove(c) end
        if lines > 6 then c.wait = nil; c.at = time; say("not allowed here"); return end      -- and the red warning as one more
        here("build.scan_objects limit=0", function(d)
            held = things(d); c.wait = nil; c.at = time
            local last = 0
            for id in pairs(held) do last = math.max(last, tonumber(id)) end      -- the newest thing: the one in hand, if it is new
            parts, look = colours(last)
        end)
        -- for a moment the game does not listen to player 2: a held LB would change tabs there
        c[1] = function() G.SetPlayerControllerID(p, 0); p:ChangeUIInputMode(M.UIFocusMode, true); return 0.12 end
        c[2] = function()
            c.wait = true
            here("build.scan_objects limit=0", function(d)
                local rest = things(d)
                c.wait = nil; c.at = time
                p:ChangeUIInputMode(M.ControlMode, true)
                c[1] = function() G.SetPlayerControllerID(p, 1); return 0 end
                local function next(o) if c.more then c[1] = nil; shared.again(c, p, o) end end
                for id, o in pairs(held or {}) do
                    local r = rest[id]
                    local spot = " yaw=" .. o.yaw .. " floor_level=" .. o.floor
                    if not r then
                        buy(o, parts, look, rest, spot); next(o)
                        return
                    elseif r.x ~= o.x or r.y ~= o.y or r.z ~= o.z or r.yaw ~= o.yaw or r.floor ~= o.floor then
                        here("building.move_object entity_id=" .. id .. " loc_x=" .. o.x .. " loc_y=" .. o.y .. " loc_z=" .. o.z .. spot, function(a) say("moved " .. o.tid .. " " .. tostring(a):sub(1, 60)) end); next(o)
                        return
                    end
                end
                say("nothing to put down")
            end)
            return 0
        end
    end)
end
-- Undo is only in the top bar of build mode, many presses away. For whoever builds: D-pad right takes back, held it does it again. With something in hand it still turns that.
function shared.undo()
    local p = G.GetPlayerController(shared.zoi:GetWorld(), 0)
    local k = key("Gamepad_DPad_Right")
    local down, what = p:IsInputKeyDown(k), nil
    if down and not shared.back then shared.back = time
    elseif down and shared.back > 0 and time > shared.back + 0.5 then what, shared.back = "redo", -1
    elseif not down then
        if (shared.back and shared.back > 0) or (not shared.back and p:WasInputKeyJustPressed(k)) then what = "undo" end
        shared.back = nil
    end
    if not what or shared.clicking or shared.loading then return end
    here("ui.get_tree", function(t)
        local _, lines = (t:match('BuildModeToolbar[^%[]-"layer".-"nodes":%[(.-){"role":"button"') or ""):gsub('"role":"text"', "")
        if lines > 4 then return end
        here("build.get_mode_state", function(m)
            if m:find('"has_' .. what .. '":true', 1, true) then here("building." .. what, function(a) say(what .. " " .. tostring(a):sub(1, 60)) end) end
        end)
    end)
end
-- After choosing a category in the list of build mode the game leaves a controller standing there; the things themselves are another block to look for.
-- So: a category chosen goes on to its first thing. (With groups inside it the game goes to those first, and choosing one of them goes on.)
function shared.first()
    local p = G.GetPlayerController(shared.zoi:GetWorld(), 0)
    local a = key("Gamepad_FaceButton_Bottom")
    local f = shared.firsts or { next = 0 }
    shared.firsts = f
    if f.go then
        if time < f.go then return end
        f.go = nil
        here("ui.get_tree", function(t)
            local on = t:match('"ref":"[^"]*/(BW_WBP_Panel_%a+Category)/[^"]*",[^{}]-focused')
            if not on or (f.was == "BW_WBP_Panel_MiddleCategory" and on ~= f.was) then return end
            local best, name
            for n, x, y in t:gmatch('"ref":"[^"]*/BW_TileView_Object/([^"/]+)/BW_Button_Click",[^{}]-"rect":%[(%-?[%d%.]+),(%-?[%d%.]+)') do
                local at = tonumber(y) * 10000 + tonumber(x)
                if not best or at < best then best, name = at, n end
            end
            if not name then return end
            local all = UE.TArray(UE.UUserWidget)
            UE.UWidgetBlueprintLibrary.GetAllWidgetsOfClass(shared.zoi:GetWorld(), all, UE.UUserWidget, false)
            for i = 1, all:Length() do
                local w = all:Get(i)
                if w:GetName() == name then w.BW_Button_Click:SetUserFocus(p); say("on to the first thing"); return end
            end
        end)
        return
    end
    local down = p:IsInputKeyDown(a)
    if down and not f.down then
        here("ui.get_tree", function(t) f.was = t:match('"ref":"[^"]*/(BW_WBP_Panel_%a+Category)/[^"]*",[^{}]-focused') end)
        f.pressed = f.was ~= nil
    elseif not down and f.down and f.pressed then f.pressed = nil; f.go = time + 0.35 end
    f.down = down
end
function shared.click()
    local p = G.GetPlayerController(shared.zoi:GetWorld(), 0)
    local M, c = INZOI.EB1UIInputMode, shared.clicking
    if c then
        if c.wait or time < c.at then
            if time > c.start + 4 then shared.clicking = nil; G.SetPlayerControllerID(p, 1); say("click given up") end
            return
        end
        local f = table.remove(c, 1)
        if f then c.at = time + (f() or 0) else shared.clicking = nil end
        return
    end
    -- with the next button the game is back on the controller, and then belongs on the tools of what was picked
    if shared.picked and p:IsGamePadDevice() then
        shared.picked = nil; p:ChangeUIInputMode(M.UIFocusMode, true); shared.tomove = time + 0.12
        here("build.get_mode_state", function(m) say("controller back, picked " .. (m:match('"selected_count":(%d+)') or "?")) end)
    end
    -- the game comes back to the last tool used, which can be Sell: always start on Move
    if shared.tomove and time > shared.tomove then
        shared.tomove = nil
        try("first tool", function()
            local all = UE.TArray(UE.UUserWidget)
            UE.UWidgetBlueprintLibrary.GetAllWidgetsOfClass(shared.zoi:GetWorld(), all, UE.UUserWidget, false)
            for i = 1, all:Length() do
                local w = all:Get(i)
                if w:GetName():find("^WBP_Build_BuildMode_C") then w.WBP_Build_Menu_v2.Button_Move:SetUserFocus(p); return end
            end
        end)
    end
    local a = key("Gamepad_FaceButton_Bottom")
    local down = p:IsInputKeyDown(a)
    local tap = (shared.adown and not down) or (not down and not shared.adown and p:WasInputKeyJustPressed(a))
    shared.adown = down
    if not tap or shared.loading then return end
    local more = p:IsInputKeyDown(key("Gamepad_LeftShoulder"))
    here("ui.list_windows", function(d)
        if shared.clicking or not d:find('"BuildMode"', 1, true) then return end
        local w, h = d:match('"ControlModePointer".-"rect":%[[%d%.%-]+,[%d%.%-]+,([%d%.]+),([%d%.]+)%]')
        if not w then return end
        local line = "ui.click x=" .. math.floor(w / 2) .. " y=" .. math.floor(h / 2)
        local c
        c = { at = time, start = time, wait = true, more = more,
            function()
                G.SetPlayerControllerID(p, 0)
                -- a click makes the game change over to the PC's own mouse and pick what is under that, wherever it was left: so change over first, then put it on the pointer
                p:ChangeUIInputMode(M.CursorMode, true)
                return 0.1
            end,
            function()
                local ok, e = pcall(function() p:SetMouseLocation(math.floor(w / 2), math.floor(h / 2)) end)
                if not ok then say("mouse FAILED " .. tostring(e)) end
                return 0.05
            end,
            function()
                here(line, function() end); say("click at the pointer")
                return 0.12
            end,
            function()
                G.SetPlayerControllerID(p, 1)
                here("build.get_mode_state", function(m)
                    local n = tonumber(m:match('"selected_count":(%d+)')) or 0
                    shared.picked = n > 0 or nil; say("clicked, picked " .. n)
                end)
                return 0
            end }
        shared.clicking = c
        here("build.get_mode_state", function(m)
            c.wait = nil
            if m:find('"selection_mode":"Default"', 1, true) then shared.ready(c, p, 2)
            elseif m:find('"selection_mode":"NoSelection"', 1, true) then shared.place(c, p) end
        end)
    end)
end
-- when player 1 opens a menu the game puts every controller on it: player 2's goes straight back to their own half
function shared.apart2()
    if not shared.root then toroot(true) end
    local r = shared.root
    if not r or not pc2 then return end
    local ok, on = pcall(function() return r:HasUserFocus(pc2) or r:HasUserFocusedDescendants(pc2) end)
    if not ok then shared.root = nil; return end
    if on then
        try("own focus", function()
            if time < (shared.freed or 0) + 1 then return end
            shared.stuck = time < (shared.freed or -9) + 1.5      -- the gentle way did not help (after a card that both could answer)
            shared.freed = time
            if shared.stuck then
                local p = G.GetPlayerController(shared.zoi:GetWorld(), 0)
                local l = leaf(p)
                UE.UWidgetBlueprintLibrary.SetFocusToGameViewport()
                if l and l ~= r then l:SetUserFocus(p) end
            else UE.UWidgetBlueprintLibrary.SetInputMode_GameAndUIEx(pc2, nil, 0, false, false) end
            say("controller 2 back to its half" .. (shared.stuck and ", for good" or ""))
        end)
    end
    -- While player 1 has a menu open the game keeps every B for it, player 2's too, and never passes it on. With a menu of player 2's open,
    -- a B that throws player 1 off their button is taken as player 2's: their menu closes and player 1 gets the button back.
    try("player 1's button", function()
        local p = G.GetPlayerController(shared.zoi:GetWorld(), 0)
        local l = leaf(p)
        if (l ~= nil) ~= (shared.p1menu == true) then shared.p1menu = l ~= nil; if menu then shared.paint(true) end end
        if l and l ~= r then shared.p1leaf, shared.p1seen = l, time
        elseif l == r and menu and shared.p1leaf and time < shared.p1seen + 0.3 then
            p:ChangeUIInputMode(INZOI.EB1UIInputMode.UIFocusMode, true); shared.p1leaf:SetUserFocus(p)
            if menu.back then menu.back() else menu = nil end
            shared.paint(true); say("player 2's B, player 1 back on " .. shared.p1leaf:GetName())
        end
    end)
end
-- The game shows a house up to the floor player 1 is on, for the whole screen. With the players on different floors each gets their own:
-- what player 2 needs and the game has switched off is switched on and kept out of player 1's picture, and the other way round.
local house, opened, lists = nil, {}, false
local kept = { {}, {} }      -- what player 2 does not get to see: parts, things
function shared.forget()      -- the world is gone and the house with it
    house, opened, lists, kept = nil, {}, false, { {}, {} }
    shared.floorkey, shared.low, shared.wallseen, shared.lit, shared.kinds, shared.nohouse, shared.stood = nil, nil, nil, nil, nil, nil, nil
end
local function storeys(at)      -- the house player 2 is in: its floors by height, with the walls, floors and ceilings of each
    local w, h, parts = shared.zoi:GetWorld(), nil, {}
    if not shared.kinds then      -- the kinds of thing houses are made of: looked up once, after that only those are asked for
        local all, k = UE.TArray(UE.AActor), {}
        G.GetAllActorsOfClass(w, UE.AActor, all)
        for i = 1, all:Length() do
            local c = all:Get(i):GetClass(); local n = c:GetName()
            if n == "BP_WallObjects2_C" then k[1] = c elseif n == "BP_FloorObjects_C" then k[2] = c end
            if k[1] and k[2] then shared.kinds = k; break end
        end
        if not shared.kinds then return end
    end
    for n, kind in ipairs(shared.kinds) do
        local some = UE.TArray(kind); G.GetAllActorsOfClass(w, kind, some)
        for i = 1, some:Length() do
            local a, c, e = some:Get(i), UE.FVector(), UE.FVector()
            a:GetActorBounds(false, c, e, false)
            if math.abs(at.X - c.X) < e.X + 100 and math.abs(at.Y - c.Y) < e.Y + 100 then
                parts[#parts + 1] = a
                if n == 2 then h = { x = c.X, y = c.Y, ex = e.X + 150, ey = e.Y + 150, ix = e.X, iy = e.Y, at = {}, base = {}, lost = {} } end
            end
        end
    end
    if not h then return end
    local function level(z)
        z = math.floor(z + 0.5)
        if not h.at[z] then h.at[z] = { z = z, parts = {}, under = {}, walls = {} }; h.base[#h.base + 1] = z end
        return h.at[z]
    end
    local ceilings = {}
    for _, a in ipairs(parts) do
        local list, wall, lost = a:K2_GetComponentsByClass(UE.UPrimitiveComponent), nil, {}
        for k = 1, list:Length() do
            local c = list:Get(k)
            local n = c:GetName()
            if n:find("^RoomFloor") then local l = level(c:K2_GetComponentLocation().Z); l.parts[#l.parts + 1] = c
            elseif n:find("^RoomCeiling") then ceilings[#ceilings + 1] = c
            elseif n:find("^DynamicMeshComponent_") then      -- the walls of a floor, followed by two unseen pieces that know where they stand
                if c:GetNumMaterials() > 0 then if wall then lost[#lost + 1] = wall end; wall = c
                elseif wall then
                    local o, was = UE.FVector(), c:GetCollisionEnabled()
                    if was == 0 then c:SetCollisionEnabled(1) end      -- on floors the game has switched off it does not answer: on for the question only
                    local d = c:GetClosestPointOnCollision(UE.FVector(at.X, at.Y, -50000), o)
                    if was == 0 then c:SetCollisionEnabled(0) end
                    if d > 0 then local l = level(o.Z); l.parts[#l.parts + 1] = wall; l.walls[#l.walls + 1] = { wall, c }; wall = nil end
                end
            end
        end
        if wall then lost[#lost + 1] = wall end
        for _, w in ipairs(lost) do h.lost[#h.lost + 1] = w end
    end
    table.sort(h.base)
    local bare = {}
    for _, b in ipairs(h.base) do if #h.at[b].walls == 0 then bare[#bare + 1] = b end end
    if #h.lost == 1 and #bare == 1 then local l = h.at[bare[1]]; l.parts[#l.parts + 1] = h.lost[1]; l.walls[1] = { h.lost[1], h.lost[1] }
        local ok, e = pcall(function()      -- its helper pieces are empty: the wall itself gets a shape, for the camera's ball alone
            local p = h.lost[1]
            shared.shaped = shared.shaped or {}
            if shared.shaped[p:GetName()] then if p:GetCollisionEnabled() == 0 then p:SetCollisionEnabled(1) end; return end
            shared.shaped[p:GetName()] = true; say("wall of floor " .. bare[1] .. " gets a shape")
            p:SetCollisionResponseToAllChannels(0); p:SetCollisionResponseToChannel(7, 2)
            p:EnableComplexAsSimpleCollision(); p:SetCollisionEnabled(1); p:UpdateCollision(false)
        end)
        if not ok then say("wall of floor " .. bare[1] .. " got no shape: " .. tostring(e)) end
    end
    for _, c in ipairs(ceilings) do
        local z = c:K2_GetComponentLocation().Z
        for _, b in ipairs(h.base) do if z < b and z > b - 40 then local u = h.at[b].under; u[#u + 1] = c end end
    end
    return h
end
-- Everything that stands or hangs on each floor. The world has thousands of things: a few are looked at every frame, so that the picture never waits for it
-- (a button tapped during a long frame is never seen). Looked through again now and then for what was bought or built.
-- signs of a shop inside a city building: the building itself, or the light zone of the shop (that one is there even when player 1 is far away and the building is only a stand-in)
shared.roofed = { BPP_Bldg = true, BPP_bldg = true, B1PostProcessVolume = true }
function shared.sort()
    local h = house
    if not h then return end
    local j = h.job
    if not j then
        if h.things and time < h.till then return end
        j = { all = UE.TArray(UE.AActor), at = 0, things = {}, names = {} }; h.job = j
        for k = 1, #h.base do j.things[k] = {} end
        G.GetAllActorsOfClass(shared.zoi:GetWorld(), UE.AActor, j.all)
        j.n = j.all:Length()
        return
    end
    local many = not h.things and 900 or time < (h.new or 0) and 500 or 120      -- the first look at a house is in a hurry: until it is done its furniture is missing for player 2
    for i = j.at + 1, math.min(j.at + many, j.n) do pcall(function()
        local a = j.all:Get(i)
        local p = a:K2_GetActorLocation()
        if not h.cover and math.abs(p.X - h.x) < 5000 and math.abs(p.Y - h.y) < 5000 and shared.roofed[a:GetClass():GetName():match("^BPP_[Bb]ldg") or a:GetClass():GetName()] then      -- a shop inside a city building: there is no looking in from above
            local c, e = UE.FVector(), UE.FVector()
            a:GetActorBounds(false, c, e, false)
            if e.X < 8000 and math.abs(h.x - c.X) < e.X and math.abs(h.y - c.Y) < e.Y and c.Z + e.Z > h.base[#h.base] + 250 then h.cover = true; say("this place is inside a city building: the camera stays under the ceiling") end
        end
        if math.abs(p.X - h.x) > h.ex or math.abs(p.Y - h.y) > h.ey then return end
        for k, b in ipairs(h.base) do
            if p.Z >= b - 30 and p.Z < (h.base[k + 1] and h.base[k + 1] - 30 or b + 3000) then
                local n = a:GetClass():GetName()
                if n:find("^BP_") and not n:find("Objects") and not n:find("SiteArea") and not n:find("Streaming") and not n:find("Controller") then
                    local l = j.things[k]; l[#l + 1] = a; j.names[#j.names + 1] = k .. a:GetName()
                end
                return
            end
        end
    end) end
    j.at = j.at + many
    if j.at < j.n then return end
    table.sort(j.names)
    local names = table.concat(j.names, " ")
    if names ~= h.names then
        h.things, h.names, shared.floorkey, shared.low = j.things, names, nil, nil
        for _, l in pairs(h.at) do l.tall = nil end
    end
    if not h.toldn then h.toldn = true; say(string.format('house known: %d things looked at', j.n)) end
    h.new = h.new or time + 20      -- a place just entered is still arriving: looked through more often at first
    h.job, h.till = nil, time + (time < h.new and 1 or 45)
end
local function band(h, k, f) for _, a in ipairs(h.things and h.things[k] or {}) do pcall(f, a) end end
local function shut()      -- as the game had it
    for _, o in ipairs(opened) do pcall(function()
        if not o.level.shown then if o.part then o.part:SetVisibility(false, false) else o.actor:SetActorHiddenInGame(true) end end
    end) end
    opened, kept, shared.low = {}, { {}, {} }, nil
    if lists then
        lists = false
        local p1 = shared.zoi and G.GetPlayerController(shared.zoi:GetWorld(), 0)
        for _, p in ipairs({ p1 or false, pc2 or false }) do if p then pcall(function() p.HiddenActors:Clear(); p.HiddenPrimitiveComponents:Clear() end) end end
    end
end
function shared.floors(on)
    if not on then if house then for _, b in ipairs(house.base) do pcall(function() shared.shows(house.at[b]) end) end end; shut(); house = nil; shared.floorkey = nil; return end
    local z = find(two)
    if not z then return end
    local at = free or z:K2_GetActorLocation()
    local h = house
    if not h or math.abs(at.X - h.x) > h.ex or math.abs(at.Y - h.y) > h.ey then
        h = storeys(at); 
        if not h then if house or shared.floorkey then shared.floors(false) end; shared.nohouse = time + 3; return end
        h.till = 0; house = h; shared.floorkey = nil; shared.lookagain = time + 1
    elseif time > (shared.lookagain or 0) then shared.lookagain = time + 5      -- the game sometimes builds floors and walls anew: then the old ones are of no use
        local now = storeys(at)
        local function sum(x) local t = {}; for _, b in ipairs(x.base) do for _, l in ipairs({ x.at[b].parts, x.at[b].under }) do for _, c in ipairs(l) do t[c] = b; t[1] = (t[1] or 0) + 1 end end end return t end
        if now and #now.base > 0 then
            local a, b, new = sum(h), sum(now), 0
            for c, k in pairs(b) do if c ~= 1 and a[c] ~= k then new = new + 1 end end
            if new > 0 or a[1] ~= b[1] then
                say("the house was built anew: " .. new .. " new parts of " .. (b[1] or 0) .. ", before " .. (a[1] or 0))
                now.things, now.names, now.toldn, now.new, now.cover, now.till = h.things, h.names, h.toldn, h.new, h.cover, 0
                shut(); house = now; h = now; shared.floorkey = nil; shared.wallseen = nil
            end
        end
    end
    local mine = h.base[1]
    for _, b in ipairs(h.base) do if b <= at.Z + 20 then mine = b end end
    local key = tostring(mine)
    for _, b in ipairs(h.base) do key = key .. (shared.shows(h.at[b]) and " +" or " -") .. b end
    if key == shared.floorkey then return end
    shared.floorkey = key
    shared.lookagain = math.min(shared.lookagain or 0, time + 0.8)
    shut()
    local p1 = G.GetPlayerController(shared.zoi:GetWorld(), 0)
    local n1, n2 = 0, 0
    for k, b in ipairs(h.base) do
        local l = h.at[b]
        if b <= mine and not l.shown then      -- only for player 2
            lists = true
            for _, c in ipairs(l.parts) do if not c:IsVisible() then c:SetVisibility(true, false); opened[#opened + 1] = { part = c, level = l } end; p1.HiddenPrimitiveComponents:Add(c); n1 = n1 + 1 end
            band(h, k, function(a)
                if a.bHidden then a:SetActorHiddenInGame(false); opened[#opened + 1] = { actor = a, level = l } end
                p1.HiddenActors:Add(a); n1 = n1 + 1
            end)
        elseif b > mine and l.shown then      -- only for player 1
            lists = true
            for _, t in ipairs({ l.parts, l.under }) do for _, c in ipairs(t) do pc2.HiddenPrimitiveComponents:Add(c); kept[1][#kept[1] + 1] = c; n2 = n2 + 1 end end
            band(h, k, function(a) pc2.HiddenActors:Add(a); kept[2][#kept[2] + 1] = a; n2 = n2 + 1 end)
        end
    end
    say(string.format("%.1f s after joining: ", time - (shared.intime or 0)) .. "floors " .. key .. ": opened " .. #opened .. ", kept from player 1 " .. n1 .. ", from player 2 " .. n2)
end
-- Is player 2's place really furnished? Sometimes the game does not notice them there and leaves everything in it unseen.
-- Everything is there, only unseen: then it is switched on here, and off again when nobody is near any more.
function shared.dark(all)
    local p1 = find(one); local o = not all and p1 and p1:K2_GetActorLocation()
    for _, a in ipairs(shared.lit or {}) do pcall(function()
        local p = a:K2_GetActorLocation()
        if not o or (p.X - o.X) ^ 2 + (p.Y - o.Y) ^ 2 > 6000 ^ 2 then a:SetActorHiddenInGame(true) end
    end) end
    for _, c in ipairs(shared.litfloor or {}) do pcall(function()
        local p = c:K2_GetComponentLocation()
        if not o or (house and (house.x - o.X) ^ 2 + (house.y - o.Y) ^ 2 or (p.X - o.X) ^ 2 + (p.Y - o.Y) ^ 2) > 6000 ^ 2 then c:SetVisibility(false, false) end
    end) end
    shared.lit, shared.litfloor = nil, nil
end
function shared.empty()
    local h, z = house, find(two)
    if h ~= shared.looked then
        if shared.lit then shared.dark() end
        shared.looked = h; shared.emptyat = 0
    end
    if not h or not h.things or not z or time < shared.emptyat or shared.inside(two) then return end
    shared.emptyat = time + 2
    try("furnished", function()
        local at, hid, all = z:K2_GetActorLocation(), {}, 0
        for n, b in ipairs(h.base) do if b <= at.Z + 20 then
            for _, a in ipairs(h.things[n] or {}) do pcall(function() local x = a.bHidden; all = all + 1; if x then hid[#hid + 1] = a end end) end
        end end
        local p1 = find(one); local o = p1 and p1:K2_GetActorLocation()
        local away = o and (h.x - o.X) ^ 2 + (h.y - o.Y) ^ 2 > 6000 ^ 2
        if #hid == 0 and not (shared.lit and away) then return end
        if not (shared.lit and away) and (all < 6 or #hid < all * 0.6) then return end      -- a few unseen things are the game's business; in a place we switched on ourselves whatever arrives later counts too
        shared.lit = shared.lit or {}
        local ground = 0
        if away then      -- its floors and walls are put away as well: under them the street would show
            shared.litfloor = shared.litfloor or {}
            for _, b in ipairs(h.base) do if b <= at.Z + 20 then
                for _, c in ipairs(h.at[b].parts) do pcall(function() if not c:IsVisible() then c:SetVisibility(true, false); table.insert(shared.litfloor, c); ground = ground + 1 end end) end
            end end
        end
        if #hid + ground == 0 then return end
        say(string.format("the place is empty, %d of %d unseen: switched on, and %d parts of the house", #hid, all, ground))
        for _, a in ipairs(hid) do pcall(function() a:SetActorHiddenInGame(false); table.insert(shared.lit, a) end) end      -- one may be gone by now
    end)
end
-- The game folds away what stands in front of player 1 only. When a wall or something tall stands between player 2 and their Zoi, it goes from player 2's picture:
-- that one thing, or the walls of that floor.
local FLAT = { "Door", "Window", "Curtain", "Frame", "Towel", "WallAir", "Sign", "Switch" }      -- what would be left hanging in the air
local function through(t, a, b)      -- does the line from a to b go through this thing? (its box, a bit smaller)
    local from, to = 0, 0.97
    for _, k in ipairs({ "X", "Y", "Z" }) do
        local lo, hi, d = t.c[k] - t.e[k] * 0.9, t.c[k] + t.e[k] * 0.9, b[k] - a[k]
        if math.abs(d) < 1 then if a[k] < lo or a[k] > hi then return false end
        else
            local u, v = (lo - a[k]) / d, (hi - a[k]) / d
            if u > v then u, v = v, u end
            from, to = math.max(from, u), math.min(to, v)
            if from > to then return false end
        end
    end
    return math.abs(b.X - t.c.X) > t.e.X or math.abs(b.Y - t.c.Y) > t.e.Y      -- not what they stand in, sit in or lie on
end
function shared.walls()
    local h, z = house, find(two)
    if not h or not z or not shared.floorkey then return end
    local at, eye = free or z:K2_GetActorLocation(), cam:K2_GetActorLocation()      -- looking around: what they look at counts, not where their Zoi is
    local to = UE.FVector(at.X, at.Y, at.Z + 40)
    local mine, number = h.base[1], 1
    for k, b in ipairs(h.base) do if b <= at.Z + 20 then mine, number = b, k end end
    local l = h.at[mine]
    if not l.tall then
        if not h.things then return end
        l.tall = {}
        band(h, number, function(a)
            if a:GetClass():GetName():find("Character") then return end
            local c, e = UE.FVector(), UE.FVector()
            a:GetActorBounds(false, c, e, false)
            if e.Z > 55 and e.X < 600 and e.Y < 600 then l.tall[#l.tall + 1] = { a = a, c = c, e = e, n = #l.tall + 1 } end
        end)
    end
    -- not one thin line: head, feet and both shoulders, so nothing covers half of them either
    local dx, dy = eye.X - at.X, eye.Y - at.Y
    local far = math.max(1, math.sqrt(dx * dx + dy * dy)); dx, dy = dx / far * 45, dy / far * 45
    local ends = { to, UE.FVector(at.X, at.Y, at.Z + 75), UE.FVector(at.X, at.Y, at.Z - 50), UE.FVector(at.X - dy, at.Y + dx, at.Z + 30), UE.FVector(at.X + dy, at.Y - dx, at.Z + 30) }
    local key = ""
    for _, t in ipairs(l.tall) do
        local hit = false
        for _, p in ipairs(ends) do if through(t, eye, p) then hit = true; break end end
        if hit then t.till = time + 1.5 end      -- a moment longer: no flicker while walking past
        if time < (t.till or 0) then key = key .. " " .. t.n end
    end
    local w0 = shared.wallseen
    if not w0 or w0.l ~= l or math.abs(w0.x - eye.X) + math.abs(w0.y - eye.Y) + math.abs(w0.z - eye.Z) + math.abs(w0.a - at.X) + math.abs(w0.b - at.Y) > 25 then      -- only asked again after a move
        w0 = { l = l, x = eye.X, y = eye.Y, z = eye.Z, a = at.X, b = at.Y, on = false }; shared.wallseen = w0
        for _, w in ipairs(l.walls) do
            local was = w[2]:GetCollisionEnabled()
            if was == 0 then w[2]:SetCollisionEnabled(1) end
            for k = 0, 17 do
                local t = k / 18
                local d = w[2]:GetClosestPointOnCollision(UE.FVector(eye.X + (to.X - eye.X) * t, eye.Y + (to.Y - eye.Y) * t, eye.Z + (to.Z - eye.Z) * t), UE.FVector())
                if d >= 0 and d < 20 then w0.on = true; break end
            end
            if was == 0 then w[2]:SetCollisionEnabled(0) end
        end
    end
    local blocked = w0.on
    if blocked then shared.lowtill = time + 1.5 end
    local low = time < (shared.lowtill or 0)
    if low then key = key .. " walls" end
    if key == (shared.low or "") then return end
    shared.low, lists = key, true
    pc2.HiddenPrimitiveComponents:Clear(); pc2.HiddenActors:Clear()
    for _, c in ipairs(kept[1]) do pc2.HiddenPrimitiveComponents:Add(c) end
    for _, a in ipairs(kept[2]) do pcall(function() pc2.HiddenActors:Add(a) end) end
    for _, t in ipairs(l.tall) do if time < (t.till or 0) then pcall(function() pc2.HiddenActors:Add(t.a) end) end end
    if low then
        for _, w in ipairs(l.walls) do pc2.HiddenPrimitiveComponents:Add(w[1]) end
        band(h, number, function(a)
            local n = a:GetClass():GetName()
            for _, x in ipairs(FLAT) do if n:find(x) then pc2.HiddenActors:Add(a); return end end
        end)
    end
    say("out of player 2's sight:" .. key)
end
function shared.shows(l)      -- does the game show this floor? The ceiling below it tells: that one is never touched here
    l.shown = l.z == house.base[1] or #l.under == 0
    for _, c in ipairs(l.under) do if c:IsVisible() then l.shown = true; break end end
    return l.shown
end
-- What a Zoi does at school or at work: the game's own list. For somebody player 1 does not play, the game opens it on the right, in player 2's half.
-- It never listens to a second controller, so it stays unseen; its entries are shown in player 2's own panel and pressed there.
local HOLE = "WBP_PlayerChangeWidget/BW_WBP_InteractionRabbitHole/BW_ListView_List_2"
function shared.classlook(v)
    pcall(function() shared.hole.BW_ListView_List_2:SetVisibility(0) end)
    for _, k in ipairs({ "BW_ListView_List_2", "BW_Text_Name_2", "BW_WBP_RabbitHoleInfoButton_2" }) do pcall(function() shared.hole[k]:SetRenderOpacity(v) end) end
end
function shared.school()
    local inside, face = shared.inside(two)
    if not inside then return false end
    local ok, e = pcall(function() face.BW_WBP_RabbitHoleButton:OnClickedButton() end)
    if not ok then say("school list FAILED " .. tostring(e)); return false end
    shared.classlook(0)
    menu = { title = names[two] or "", id = two, rows = {}, at = 1 }
    shared.class = { menu = menu, id = two, face = face, next = time + 0.2, stop = time + 4 }
    return true
end
function shared.classpick(c)      -- true while it is still being done. These choices are no ordinary actions, only a click on the game's own entry starts them.
    if time < c.next then return true end
    c.try = c.try + 1
    local list = shared.hole.BW_ListView_List_2
    if c.try == 1 then
        c.next = time + 0.15
        list:SetVisibility(0)
        return true
    elseif c.try < 10 and not c.clicked then
        c.next = time + 0.15
        if c.try % 3 == 2 then      -- the entry only exists while it is scrolled into view
            for k = 0, list:GetNumItems() - 1 do
                if tostring(list:GetItemAt(k).DisplayString) == c.want then
                    here("ui.get_tree", function(d)
                        local ref = d:match('"ref":"([^"]*BW_ListView_List_2)"')
                        if ref then here("ui.scroll to=index index=" .. k .. " ref=" .. ref, function() end) end
                    end)
                    return true
                end
            end
        end
        here("ui.get_tree", function(d)
            for e in d:gmatch('"ref":"([^"]*/BW_ListView_List_2/[^"/]*)"') do
                local _, stop = d:find(e, 1, true)
                local rest = d:sub(stop + 2, (d:find('"ref":', stop, true) or #d))
                if rest:match('"text":"([^"]*)"') == c.want then here("ui.click ref=" .. e, function() c.clicked = true end); return end
            end
        end)
        if c.clicked then c.next = time + 0.25 end
        if not c.clicked and c.try == 9 then say("school choice FAILED " .. c.want); here("ui.get_tree", function(d) local a = d:find("BW_ListView_List_2", 1, true) or 1; say(d:sub(a, a + 900)) end) end
        return true
    end
    local p = G.GetPlayerController(shared.zoi:GetWorld(), 0)      -- the click counted as player 1's mouse: back to their controller
    if c.clicked and not shared.p1menu then p:ChangeUIInputMode(INZOI.EB1UIInputMode.ControlMode, true) end
    c.press = nil; return false
end
function shared.classtick()      -- fills the panel, closes the game's list again when player 2 leaves it
    local c = shared.class
    if c.press and c.press(c) then return end
    if menu ~= c.menu or c.id ~= two then
        shared.class = nil
        shared.classlook(1)
        if not c.clicked then pcall(function() c.face.BW_WBP_RabbitHoleButton:OnClickedButton() end) end      -- a choice closes it by itself
        return
    end
    if c.done or time < c.next then return end
    c.next = time + 0.1
    local list = shared.hole.BW_ListView_List_2
    local n = list:IsVisible() and list:GetNumItems() or 0
    if n == 0 then if time > c.stop then menu = nil; say("no school list"); paint(true) end return end
    for k = 0, n - 1 do
        local x = list:GetItemAt(k)
        local name = tostring(x.DisplayString)
        if x.IsProgressIcon or x.IsShowLeftTag then menu.title = (names[two] or "") .. ": " .. name end
        if not x.IsDimmed and name ~= "" then
            local bag = tostring(x.InteractionBagId)
            menu.rows[#menu.rows + 1] = { name = name, go = function()
                say("player 2 picks " .. name .. " = " .. bag)
                shared.titles[bag] = name
                c.press, c.try, c.next = shared.classpick, 0, time; c.want = name
                menu = nil; paint(true)
            end }
        end
    end
    table.sort(menu.rows, function(a, b)      -- the game deals them out in another order every time
        return a.name < b.name
    end)
    c.done = true; paint(true)
    list:SetVisibility(1)      -- its frames show even at no opacity
end
function shared.begin(name, open)
    if shared.turn or shared.partsoff[name] or shared.partsoff["Player 2's full-screen menus"] then return end
    menu = nil
    shared.turn = { name = name, id = two, back = one, open = open, start = time, step = 1, at = time }
    say("player 2 takes over for " .. name)
end
-- an action can open a page of the game (flowers, furniture, handicraft): does this one come from player 2's order?
function shared.theirs()
    local o = shared.ordered
    return o ~= nil and (time < o.at + 4 or about(two).bag == o.bag) and not shared.partsoff["Player 2's full-screen menus"]
end
function shared.takepage(page)      -- it is open already: only the controllers and the picture change
    menu = nil; shared.ordered = nil
    shared.turn = { name = page, id = two, back = one, same = true, open = function() end, start = time, step = 3, at = time, again = time + 1.5, seen = true, last = time }
    toroot(true)
    local on = shared.root and leaf(G.GetPlayerController(shared.zoi:GetWorld(), 0))      -- the button the page starts on
    say("page starts on " .. (on and on:GetName() or "nothing"))
    leave("player 2 opened " .. page); pads(1)
    if on then shared.turn.on = on else toroot() end
end
function shared.turning()      -- every quarter second while it is player 2's turn
    local t = shared.turn
    if t.on then      -- a moment after the controllers changed places
        local on = t.on; t.on = nil
        try("page focus", function() if on:IsValid() then on:SetUserFocus(G.GetPlayerController(shared.zoi:GetWorld(), 0)); shared.on = nil end end)
    end
    if t.step == 1 then
        leave("player 2 opens " .. t.name); pads(1)
        if t.name == "Map" or t.name == "Build mode" or t.name == "Game menu" then t.same = true      -- the same for the whole family: no need to switch (and load) to where player 2 is
        else ask("entity.possess entity_id=" .. t.id) end
        t.step, t.at = 2, time
    elseif t.step == 2 then
        if not shared.loading and (((t.same or t.now == t.id) and time > t.at + 1) or time > t.at + 20) then t.step, t.at, t.again = 3, time, time + 1.5; toroot(); t.open(t) end
    else
        local a, b, full = big()
        local open = a or b or shared.phase ~= "in_game"
        if t.missed and not open and time > t.again then t.missed = nil; t.again = time + 1.5; t.open(t) end      -- the screen was not there yet
        if full == "BuildMode" and not t.rooted and not shared.loading then t.rooted = true; toroot() end      -- entering it loads a new screen
        if open then t.seen, t.last = true, time end
        if (t.seen and not shared.loading and time > t.last + 1.2) or (not t.seen and time > t.at + 12) then
            say("player 2's turn ends (" .. t.name .. (t.seen and ")" or ", nothing opened)"))
            shared.turn, shared.clicking, shared.adown = nil, nil, nil; pads(0); shared.goback = { t.back, time + 0.3 }; two = t.id
        end
    end
end
-- the game's own card about a Zoi (urges, skills, ambitions, memories, career), opened on player 2's half for their Zoi
local TABS = { "Profile", "Memories", "Ambitions", "Preferences", "Values", "Career" }
function shared.opencard(tab)
    menu = nil
    shared.card = { tab = tab, step = 1, stop = time + 8, next = 0 }
    paint(true)
    here("ui.get_tree", function(d)
        local n, ref = 0
        for r in d:gmatch('"ref":"([^"]*WBP_PlayerProfile/MenuEntryBox/[^"]*/Button)"') do n = n + 1; if n == 6 then ref = r end end
        if ref and not d:find("FamilyMemberList", 1, true) then here("ui.click force=true ref=" .. ref, function() end) end
    end)
end
function shared.cardtab(d, tab)
    for ref, text in d:gmatch('"ref":"([^"]*BW_ListView_Tab/[^"/]*)","text":"([^"]*)"') do
        if text == tab then here("ui.click ref=" .. ref, function() end); return true end
    end
end
function shared.cardtick()      -- every quarter second while the card is player 2's
    local c = shared.card
    if time < c.next then return end
    c.next = time + (c.step < 3 and 0.25 or 1)
    here("ui.get_tree", function(d)
        if not d:find("FamilyMemberList", 1, true) then
            if c.step > 2 or time > c.stop then shared.card = nil; paint(true) end
            return
        end
        c.scroll = d:match('"ref":"([^"]*WBP_CatOperator[^"]*BW_ScrollBox)"')
        c.close = d:match('"ref":"([^"]*WBP_CatOperator[^"]*BW_Button_Close)"')
        if c.step == 1 and not c.top and c.scroll then      -- the card remembers how far it was scrolled; the name is at the top
            c.top = true; here("ui.scroll to=start ref=" .. c.scroll, function() end); return
        end
        if c.step == 1 then
            local n, seen = 0, {}
            for _, x in ipairs(family) do n = n + 1; if x == two then break end end
            for r in d:gmatch('"ref":"([^"]*FamilyMemberList[^"]*PlayerPortrait[^"/]*/BW_Button_Portrait)"') do seen[#seen + 1] = r end
            c.try = c.try or n
            local shown = d:match('"text":"Name"},{"role":"text","text":"([^"]*)"') or ""
            local want = shared.names[two] or ""
            if want ~= "" and shown:sub(1, #want) == want then c.step = 2; c.next = 0
            elseif #seen > 0 then      -- the likely face first, then the others until the name fits
                local k = (c.try - 1) % #seen + 1
                here("ui.click ref=" .. seen[k], function() end); c.try = c.try + 1; c.next = time + 0.5
            end
            if time > c.stop then say("card: could not find " .. want); c.step = 3 end
        elseif c.step == 2 then
            if shared.cardtab(d, c.tab) then c.step = 3; say("card of " .. tostring(shared.names[two]) .. ": " .. c.tab) elseif time > c.stop then c.step = 3 end
        end
        if c.turn then c.turn = nil; shared.cardtab(d, c.tab) end
    end)
end
local function press(find)      -- presses one of the game's own buttons, found in its screen
    here("ui.get_tree", function(d)
        local ref = find(d)
        if ref then here("ui.click force=true ref=" .. ref, function() end) elseif shared.turn then shared.turn.missed = true else say("button not found") end
    end)
end
local function corner(k)      -- the k-th of the round buttons at the bottom right
    return function(d)
        local n = 0
        for r in d:gmatch('"ref":"([^"]*WBP_PlayerProfile/MenuEntryBox/[^"]*/Button)"') do n = n + 1; if n == k then return r end end
    end
end
local OPEN = {      -- the game's own menus, for the Zoi whose turn it is
    Schedule = function() press(function(d) return d:match('"ref":"([^"]*BW_WBP_HUD_Schedule_Button/[^"]*)"') end) end,
    Map = function() here("phone.open app=MapNavigator", function() end) end,
    People = function() press(corner(7)) end,
    Phone = function() press(function(d) return d:match('"ref":"([^"]*WBP_PlayerInfo/BW_Button_SmartPhone[^"]*)"') end) end,
    Business = function() here("phone.open app=HouseholdBizApp", function() end) end,
    ["Build mode"] = function() here("build.enter_mode", function() end) end,
    Wardrobe = function() press(corner(5)) end,
    Bag = function() press(function(d) return d:match('"ref":"([^"]*WBP_PlayerInfo/BW_Button_Bag[^"]*)"') end) end,
    Car = function() press(function(d) return d:match('"ref":"([^"]*WBP_PlayerInfo/BW_Button_Vehicle[^"]*)"') end) end,
    Photo = function() press(function(d) return d:match('"ref":"([^"]*WBP_TopMenu/BW_Button_PhotoMode[^"]*)"') end) end,
    ["Game menu"] = function() press(function(d) return d:match('"ref":"([^"]*WBP_TopMenu/WBP_Button_GameMenu/Button[^"]*)"') end) end,
}
function shared.speed(way)      -- player 2 presses the game's own speed buttons: pause, 1, 1.5, 3, 5
    ask("environment.get_simulation", function(d)
        local at, x = 1, tonumber((d or ""):match('"time_scale":([%d%.]+)'))
        if not x then say("speed: no answer"); return end
        if not d:find('"is_paused":true', 1, true) then at = x < 1.2 and 2 or x < 2 and 3 or x < 4 and 4 or 5 end
        local to = math.max(1, math.min(5, at + way))
        if to == at then return end
        local b = ({ "Pause", "Speed1", "Speed2", "Speed3", "Speed4" })[to]
        press(function(t) return t:match('"ref":"([^"]*WBP_TimeController/BW_Button_' .. b .. ')"') end)
        say("player 2 speed " .. at .. " -> " .. to)
    end)
end
-- what a Zoi can do on their own: the groups and names of the game's own menu for player 1 (cross down). That menu itself acts on whatever
-- player 1 points at, so player 2 gets the same list on their half
local E = "Self_Emotion_Express_"
shared.alone = {
    { "Change Clothes", { { "Change into Everyday Clothes", "Self_OutfitCategory_Everyday" }, { "Change into Summer Clothes", "Self_OutfitCategory_Summer" }, { "Change into Winter Clothes", "Self_OutfitCategory_Winter" }, { "Change into Formal Attire", "Self_OutfitCategory_Formal" } } },
    { "Fitness", { { "Do Stretching", "Self_Warmup_NonAuto" }, { "Do Squats", "Self_Squat_NonAuto" } } },
    { "Personal Action", { { "Think", "Self_Logic_Lv0" }, { "Have an Idea", E .. "Eureka" }, { "Tidy Up Appearance", "Self_Appearance_Care" }, { "Fart Secretly", "Self_Karma_Farting" } } },
    { "Express Positive Emotions", { { "Laugh Brightly", E .. "Laugh" }, { "Express Joy", E .. "Delighted" }, { "Express Enthusiasm", E .. "Enthusiastic" }, { "Express Excitement", E .. "Flutter" }, { "Act Moved", E .. "Moved" }, { "Show Confidence", E .. "Confident" } } },
    { "Express Negative Emotions", { { "Cry", E .. "Cry" }, { "Express Heartbreak", E .. "Heartbroken" }, { "Express Annoyance", E .. "Irritated" }, { "Get Angry", E .. "Angry" }, { "Express Disgust", E .. "Disgusted" } } },
    { "Go Home", "Self_GoHome" },
}
function shared.personal(at)
    local id = two
    local function act(x) return function()
        local w = about(id)
        shared.titles[x[2]] = x[1]; shared.order(x[2], id, x[1])      -- without a target the game drops it without a word
        say("player 2 does " .. x[1]); menu = nil; paint(true)
    end end
    menu = { title = names[id] or "", id = id, rows = {}, at = at or 1 }
    for k, g in ipairs(shared.alone) do
        menu.rows[k] = { name = g[1], go = type(g[2]) == "string" and act(g) or function()
            menu = { title = g[1], id = id, rows = {}, at = 1, back = function() shared.personal(k) end }
            for n, x in ipairs(g[2]) do menu.rows[n] = { name = x[1], go = act(x) } end
            paint(true)
        end }
    end
    paint(true)
end
local function mine()      -- (the wheel)
    local id = two
    local w = about(id)
    menu = { title = names[id] or "", rows = {}, at = shared.wheelat or 1, wheel = true }
    for k, n in ipairs({ "Schedule", "Map", "Profile", "People", "Phone", "Bag", "Car", "Photo", "Business", "Build mode", "Wardrobe" }) do
        menu.rows[k] = { name = n, go = function()
            shared.wheelat = k
            if n == "Profile" then shared.opencard("Profile") else shared.begin(n, OPEN[n]) end
        end }
    end
    menu.rows[#menu.rows + 1] = { name = w.free and "Free will: on" or "Free will: off", go = function()
        w.free, w.freeat = not w.free, time + 2
        for i, f in ipairs(family) do      -- the portrait's own switch: only that one is remembered, a command lasts until the next change of Zoi
            if f == id and shared.faces and shared.faces[i] then try("free will", function() shared.faces[i]:OnAutonomyClicked() end) end
        end
        menu = nil; paint(true)
    end }
end
shared.reopen = mine
shared.now = function() return now end
shared.moods, shared.clock, shared.left = moods, clock, left
-- things nobody can do anything with (stairs, some doors) only cost presses: looked up quietly while the list is open, remembered for five minutes
shared.idle = {}
function shared.sift(m)
    local me = two
    local function more(k)
        if menu ~= m or two ~= me then return end
        local r = m.rows[k]
        if not r then return end
        local old = shared.idle[r.name]
        if r.thing <= 0 or r.person or (old and time - old.at < 300) or names[r.thing] then return more(k + 1) end
        ask("interaction.list_available entity_id=" .. me .. " target_entity_id=" .. r.thing, function(d)
            local some = (d or ""):find('"enabled":true', 1, true) ~= nil
            if d and d ~= "" then shared.idle[r.name] = { at = time, none = not some } end
            if menu ~= m then return end
            if not some and d and d ~= "" and k > m.at then table.remove(m.rows, k); paint(true); return more(k) end
            more(k + 1)
        end)
    end
    more(1)
end
local function around()   -- standing with their own Zoi: first pick one of the things nearby
    local p
    pcall(function() p = body2:K2_GetActorLocation() end)
    if not p then return end
    menu = { title = "Around " .. (names[two] or ""), rows = {}, at = 1, near = true }
    local seen = {}
    for _, id in ipairs(family) do
        local z = id ~= two and find(id)
        if z then pcall(function() local l = z:K2_GetActorLocation(); if (l.X - p.X) ^ 2 + (l.Y - p.Y) ^ 2 < 900 * 900 then menu.rows[#menu.rows + 1] = { thing = id, name = names[id] or "" } end end) end
    end
    for _, f in ipairs(shared.folk) do menu.rows[#menu.rows + 1] = { thing = f.id, name = f.name, person = true } end
    local _, _, d = inzoi.cli.execute(string.format("entity.scan_objects radius=8 limit=80 center_x=%.0f center_y=%.0f center_z=%.0f", p.X, p.Y, p.Z))
    for _, level in ipairs({ "[1-9]", "%-?%d+" }) do      -- shops, streets and parks have no numbered floors
        local before = #menu.rows
        for id, name in (d or ""):gmatch('"entity_id":(%d+),"name":"([^"]*)","floor_level":' .. level) do
            name = plain(name)
            local idle = shared.idle[name]
            if tonumber(id) ~= two and not seen[name] and not (idle and idle.none and time - idle.at < 300) and not name:find("Chandelier") and not name:find("Rug") and not name:find("Wall") then seen[name] = true; menu.rows[#menu.rows + 1] = { thing = tonumber(id), name = name } end
        end
        if #menu.rows > before then break end
    end
    shared.sift(menu)
end
shared.lookround = around
function open()
    if not thing then return end
    if thing.id == two then around(); return end
    local m = { title = thing.name, id = thing.id, rows = {}, at = 1, wait = true, had = {} }
    menu = m
    ask("interaction.list_available entity_id=" .. two .. " target_entity_id=" .. m.id, function(d)
        if menu ~= m then return end
        m.wait = false
        shared.titles = shared.titles or {}
        for bag, on, rest in (d or ""):gmatch('{"interaction_bag_id":"([^"]*)","enabled":(%a+)(.-)}') do
            local name = rest:match('"display_name":"(.-)"[,}]') or rest:match('"display_name":"(.-)"$')
            if name and on == "true" then
                name = plain(name); shared.titles[bag] = name
                if not m.had[name] and not (name .. bag):lower():find("sexual") then m.had[name] = true; m.rows[#m.rows + 1] = { bag = bag, name = name } end      -- each name once; the raw list has entries the game's own menu does not show
            end
        end
        paint(true)
    end)
end
local again = 0
local function choose()
    local b, y = pressed("Gamepad_FaceButton_Right"), pressed("Gamepad_FaceButton_Top")      -- Y goes back too: with a menu of player 1's open the game keeps every B
    if b or y then
        if menu.back then menu.back() else menu = nil end
        paint(true); return
    end
    if #menu.rows == 0 and not menu.wait and not menu.wheel then      -- nothing to choose: long enough to read it, then the picture is free again; A closes it too
        menu.none = menu.none or time
        if time > menu.none + (menu.near and 5 or 2.5) or pressed("Gamepad_FaceButton_Bottom") then menu = nil; paint(true) end
        return
    end
    if menu.wheel then      -- the stick points at a slice, the cross steps around
        local x, y, n = axis("Gamepad_LeftX"), axis("Gamepad_LeftY"), #menu.rows
        local at = menu.at
        if x * x + y * y > 0.2 then at = math.floor(math.deg(math.atan(x, y)) / (360 / n) + 0.5) % n + 1 end
        if pressed("Gamepad_DPad_Right") or pressed("Gamepad_DPad_Down") then at = at % n + 1 end
        if pressed("Gamepad_DPad_Left") or pressed("Gamepad_DPad_Up") then at = (at - 2) % n + 1 end
        if at ~= menu.at then menu.at = at; say("slice " .. at); paint(true) end
        if pressed("Gamepad_FaceButton_Bottom") then menu.rows[menu.at].go() end
        return
    end
    local step = 0
    local function tap(n) local ok, j = pcall(function() return pc2:WasInputKeyJustPressed(key(n)) end); return ok and j end      -- a quick second press counts, also when the first one was not seen to end
    local td, tu = tap("Gamepad_DPad_Down"), tap("Gamepad_DPad_Up")
    local d, u = td or down("Gamepad_DPad_Down") or axis("Gamepad_LeftY") < -0.5, tu or down("Gamepad_DPad_Up") or axis("Gamepad_LeftY") > 0.5
    if d or u then
        if not held.step or td or tu then step, again = d and 1 or -1, time + 0.35 elseif time > again then step, again = d and 1 or -1, time + 0.09 end
    end
    held.step = d or u
    if step ~= 0 and #menu.rows > 0 then menu.at = (menu.at - 1 + step) % #menu.rows + 1; paint(true) end
    local own = menu.rows[menu.at]
    if own and not own.bag and not own.thing then
        if own.go and pressed("Gamepad_FaceButton_Bottom") then own.go() end
    elseif pressed("Gamepad_FaceButton_Bottom") and menu.rows[menu.at] then
        local r = menu.rows[menu.at]
        if r.thing then thing = { id = r.thing, name = r.name }; open(); paint(true); return end
        local w = about(two)
        shared.order(r.bag, menu.id, r.name)
        shared.did = time
        say("player 2 chose " .. r.name)
        menu = nil; paint(true)
    end
end

local function play(dt)
    local menued = menu ~= nil
    if shared.card then
        local c = shared.card
        if pressed("Gamepad_FaceButton_Right") then
            if c.close then here("ui.click force=true ref=" .. c.close, function() end) end
            shared.card = nil; paint(true); return
        end
        local way = (pressed("Gamepad_RightShoulder") and 1 or 0) - (pressed("Gamepad_LeftShoulder") and 1 or 0)
        if way ~= 0 then
            local at = 1; for k, t in ipairs(TABS) do if t == c.tab then at = k end end
            c.tab = TABS[(at - 1 + way) % #TABS + 1]; c.turn = true; c.next = 0
        end
        local v = axis("Gamepad_LeftY")
        if v ~= 0 and c.scroll and time > (c.roll or 0) then
            c.roll = time + 0.03
            here(string.format("ui.scroll to=offset delta=%.0f ref=%s", -v * 22, c.scroll), function() end)
        end
    elseif menu then choose()
    else
        if pressed("Gamepad_FaceButton_Top") then mine(); paint(true); say("wheel") end
        if down("Gamepad_Special_Left") then      -- held: player 2 is done
            shared.bye = shared.bye or time
            if time > shared.bye + 1 then shared.bye, shared.here = nil, false; shared.goodbye(); return end
        else shared.bye = nil end
        if down("Gamepad_LeftThumbstick") then      -- held: other button signs. A mod cannot see which kind of controller it is; the page remembers the choice.
            shared.flipat = shared.flipat or time
            if shared.flipat > 0 and time > shared.flipat + 1 then shared.flipat = -1; shared.flip = (shared.flip or 0) + 1; paint(true); say("other button signs") end
        else shared.flipat = nil end
        if pressed("Gamepad_LeftShoulder") then take(nextzoi(two)); facts(); paint(true) end
        if pressed("Gamepad_RightThumbstick") then free = nil end
        if pressed("Gamepad_DPad_Right") then shared.speed(1) end
        if pressed("Gamepad_DPad_Left") then shared.speed(-1) end
        if pressed("Gamepad_DPad_Down") then shared.personal(); held.step, again = true, time + 0.5 end      -- the press that opens the list does not move it
        if pressed("Gamepad_DPad_Up") then shared.begin("Phone", OPEN.Phone); return end
        if pressed("Gamepad_Special_Right") then shared.begin("Game menu", OPEN["Game menu"]); return end
        if pressed("Gamepad_FaceButton_Bottom") and not shared.school() then look(); open(); paint(true) end
        if pressed("Gamepad_FaceButton_Left") then ask("interaction.cancel entity_id=" .. two) end
    end
    if menued then held.Gamepad_FaceButton_Bottom, held.Gamepad_FaceButton_Right = down("Gamepad_FaceButton_Bottom"), down("Gamepad_FaceButton_Right") end
    yaw = (yaw + axis("Gamepad_RightX") * 130 * dt) % 360
    pitch = math.max(-80, math.min(-12, pitch + axis("Gamepad_RightY") * 80 * dt))
    far = math.max(220, math.min(2500, far * (1 + (axis("Gamepad_LeftTriggerAxis") - axis("Gamepad_RightTriggerAxis")) * 1.4 * dt)))
    local p
    if body2 then
        local ok, l = pcall(function() return body2:K2_GetActorLocation() end)
        if ok then p = { X = l.X, Y = l.Y, Z = l.Z } else body2 = nil end
    end
    local x, y = axis("Gamepad_LeftX"), axis("Gamepad_LeftY")
    local cy, sy = math.cos(math.rad(yaw)), math.sin(math.rad(yaw))
    if not menued and (x ~= 0 or y ~= 0) then
        free = free or p
        if free then
            local v = far * 1.3 * dt
            free = { X = free.X + (cy * y - sy * x) * v, Y = free.Y + (sy * y + cy * x) * v, Z = free.Z }
        end
    end
    if p then shared.simpos = nil
    elseif two then      -- too far from player 1 to be drawn: ask the simulation where they are
        if time > (shared.nextpos or 0) then
            shared.nextpos = time + 0.5
            ask("where", function(d)
                local a, b, c = (d or ""):match("(%-?[%d%.]+),(%-?[%d%.]+),(%-?[%d%.]+)")
                if a then
                    if not shared.simpos then say("player 2 is out of sight at " .. d .. ", list " .. #(shared.list or {})) end
                    shared.simpos = { X = tonumber(a), Y = tonumber(b), Z = tonumber(c) }
                end
            end, two)
        end
        p = shared.simpos
    end
    p = free or p
    if not p then return end
    if time > (shared.wheretold or 0) then
        shared.wheretold = time + 5
        local h = "no body"
        pcall(function() h = "body hidden " .. tostring(body2.bHidden) .. " mesh " .. tostring(body2.Mesh and body2.Mesh:IsVisible()) end)
        ask("where", function(d) say(string.format("camera on %.0f,%.0f,%.0f far %.0f pitch %.0f; sim %s; %s", p.X, p.Y, p.Z, far, pitch, tostring(d), h)) end, two)
    end
    if shared.apart and time > (shared.nextshow or 0) then      -- the game hides people far from player 1's camera; show the ones player 2 is looking at
        shared.nextshow = time + 0.25
        local n, all = 0, 0
        for _, z in pairs(shared.list or {}) do pcall(function()
            local l = z:K2_GetActorLocation()
            if (l.X - p.X) ^ 2 + (l.Y - p.Y) ^ 2 < 4000 ^ 2 then
                all = all + 1
                if z.bHidden then z:SetActorHiddenInGame(false); n = n + 1 end
            end
        end) end
        if n ~= shared.shown then shared.shown = n; say("shown " .. n .. " of " .. all .. " people near player 2") end
    end
    local flat, up = math.cos(math.rad(pitch)) * far, -math.sin(math.rad(pitch)) * far
    local tilt = pitch
    if shared.lid and house and shared.roof and up > shared.lid - p.Z then      -- a low ceiling: slide along under it, looking less steeply down, rather than come close
        up = math.max(40, shared.lid - p.Z); tilt = -math.deg(math.atan(up / math.max(flat, 1)))
    end
    local k, lift = shared.near(p, UE.FVector(p.X - cy * flat, p.Y - sy * flat, p.Z + up), free)
    flat, up = flat * k, up * k + lift
    if lift > 0 then tilt = -math.deg(math.atan(up / math.max(flat, 1))) end
    pcall(function()
        cam:K2_SetActorLocationAndRotation(UE.FVector(p.X - cy * flat, p.Y - sy * flat, p.Z + up), UE.FRotator(tilt, yaw, 0), false, nil, false)
    end)
end

-- Is the house around player 2's Zoi closed above (a shop, the library, a flat: other storeys of the building follow, and the game does not list those as things that could be hidden)?
-- The game's names tell: only its "Free" homes stand alone. A family's own lots without a name in the list count as free-standing too.
function shared.inside_building()
    if house.cover then return true end
    local at = (shared.places or {})[two]
    if not at then return false end
    if not shared.sites or not shared.sites[at] and time > (shared.sitesat or 0) then
        shared.sitesat = time + 30; shared.sites = shared.sites or {}
        local _, _, d = inzoi.cli.execute("world.get_loaded_sites")
        for id, name in (d or ""):gmatch('"id":"([^"]*)","l10n":"([^"]*)"') do shared.sites[plain(name)] = id end
    end
    local id = shared.sites[at]
    return id ~= nil and not id:find("Residence_Free")
end
-- Out in the street things cannot be hidden like at home: an unseen ball goes from the Zoi to the camera, and where it is stopped (roof, wall, bus) the camera stays.
-- Gives the part of the way that is free; quick to come closer, slow to go back, and a pole in passing does not count.
-- The fronts of city buildings are only painted on: the camera would slip through and stop at a box behind them. Their parts are made solid, for our ball alone (channel 7 is used by nothing else here).
shared.solid = {}
function shared.harden(a)
    local n = a:GetName()
    if shared.solid[n] then return false end
    local cs, k0 = a:K2_GetComponentsByClass(UE.UPrimitiveComponent), 0
    local l = {}
    for k = 1, cs:Length() do pcall(function()
        local p = cs:Get(k)
        if p:GetCollisionEnabled() == 0 and p:IsVisible() then
            p:SetCollisionResponseToAllChannels(0); p:SetCollisionResponseToChannel(7, 2); p:SetCollisionEnabled(1); l[#l + 1] = p
        end
    end) end
    shared.solid[n] = l
    say("front made solid for the camera: " .. a:GetClass():GetName() .. ", " .. #l .. " parts")
    return #l > 0
end
-- the city's buildings near player 2, with their outlines; looked up again after walking a while. True if one around this point has just been made solid
function shared.blocks(p)
    local c = shared.blocklist
    if not c or (p.X - c.x) ^ 2 + (p.Y - c.y) ^ 2 > 2500 ^ 2 or time > c.t + 60 then
        c = { x = p.X, y = p.Y, t = time }; shared.blocklist = c
        local kind = UE.APackedLevelActor
        local all = UE.TArray(kind); G.GetAllActorsOfClass(world, kind, all)
        for i = 1, all:Length() do
            local a = all:Get(i); local l = a:K2_GetActorLocation()
            if (l.X - p.X) ^ 2 + (l.Y - p.Y) ^ 2 < 15000 ^ 2 and a:GetClass():GetName():find("^BPP_[Bb]ldg") then
                local o, z = UE.FVector(), UE.FVector(); a:GetActorBounds(false, o, z, false)
                c[#c + 1] = { a, o, z }
            end
        end
        say(string.format("buildings near player 2: %d of %d", #c, all:Length()))
    end
    local new = false
    for _, x in ipairs(c) do
        local o, z = x[2], x[3]
        if not x.done and math.abs(p.X - o.X) < z.X + 50 and math.abs(p.Y - o.Y) < z.Y + 50 and math.abs(p.Z - o.Z) < z.Z + 50 then
            x.done = true
            if x[1]:IsValid() and shared.harden(x[1]) then new = true end
        end
    end
    return new
end
-- the same for the walls of the storey player 2 is on, where the game keeps them without collision
function shared.solidwalls(z)
    local h, mine = house, house.base[1]
    for _, b in ipairs(h.base) do if b <= z + 20 then mine = b end end
    local n = "walls " .. mine
    if shared.solid[n] or not h.at[mine] or not h.at[mine].walls then return end
    local l, all = {}, 0
    for _, w in ipairs(h.at[mine].walls) do pcall(function()
        local p = w[2]; all = all + 1
        if p:GetCollisionEnabled() == 0 then p:SetCollisionResponseToAllChannels(0); p:SetCollisionResponseToChannel(7, 2); p:SetCollisionEnabled(1); l[#l + 1] = p end
    end) end
    shared.solid[n] = l
    say(string.format("%s made solid for the camera: %d of %d", n, #l, all))
end
function shared.soften()
    for _, x in ipairs(shared.blocklist or {}) do x.done = nil end
    for _, l in pairs(shared.solid) do for _, p in ipairs(l) do pcall(function() p:SetCollisionEnabled(0) end) end end
    shared.solid = {}
end
function shared.near(from, to, free)
    local want, lift = 1, 0
    local home = house and shared.floorkey and math.abs(from.X - house.x) < house.ix and math.abs(from.Y - house.y) < house.iy      -- really within the walls
    if shared.ball ~= false then
        local ok, e = pcall(function()
            local b = shared.ball
            if not b then
                b = world:SpawnActor(UE.ADefaultPawn, UE.FTransform(UE.FRotator(0, 0, 0):ToQuat(), UE.FVector(from.X, from.Y, from.Z)))
                b:SetActorHiddenInGame(true)
                local c = b.CollisionComponent
                c:SetSphereRadius(14, false); c:SetCollisionResponseToAllChannels(0); c:SetCollisionResponseToChannel(0, 2); c:SetCollisionResponseToChannel(1, 2); c:SetCollisionObjectType(7)
                shared.ball = b; say("camera ball ready")
            end
            local a = UE.FVector(from.X, from.Y, from.Z + 60)
            b:K2_SetActorLocation(a, false, nil, true)
            -- indoors the house's own walls and ceilings are put away for player 2 anyway: the ball learns to pass them, only the city's building around a shop counts
            shared.roof = home and shared.inside_building() or false
            local place = home and string.format("%.0f,%.0f%s", house.x, house.y, shared.roof and " in" or "") or "street"
            if shared.ballat ~= place then shared.ballat = place; shared.soften(); shared.met = nil; shared.lid = nil; b.CollisionComponent:ClearMoveIgnoreActors() end
            if shared.roof then shared.solidwalls(from.Z) end
            -- some walls have nothing solid behind them that the ball could meet: whatever city building the camera would stand in is made solid first
            if not home or shared.roof then shared.blocks(to) end
            for _ = 1, home and 12 or 1 do
                local hit = UE.FHitResult()
                b:K2_SetActorLocation(to, true, hit, false)
                if not hit.bBlockingHit then break end
                local part = hit.Component; if part and part.Get then part = part:Get() end
                local who = part and part:GetOwner()
                local kind = who and who:GetClass():GetName() or "?"
                if kind:find("^BPP_[Bb]ldg") and shared.harden(who) then b:K2_SetActorLocation(a, false, nil, true); b:K2_SetActorLocation(to, true, hit, false) end
                if not home then break end
                if shared.roof and kind == "BP_FloorObjects_C" and to.Z > from.Z then
                    local z = b:K2_GetActorLocation().Z - 12
                    if z > from.Z + 60 and (not shared.lid or z < shared.lid - 1) then shared.lid = z; say(string.format("ceiling at %.0f, Zoi at %.0f", z, from.Z)) end
                end
                if not kind:find("^BP_") or shared.roof and (kind == "BP_FloorObjects_C" or kind:find("^BP_WallObjects")) then if shared.met ~= kind then shared.met = kind; say("camera meets " .. kind .. " " .. (who and who:GetName() or "")) end break end
                b.CollisionComponent:IgnoreActorWhenMoving(who, true)
                b:K2_SetActorLocation(a, false, nil, true)      -- from the start again: a ball resting against the ceiling slips through whatever touches it there
            end
            local l = b:K2_GetActorLocation()
            local all = math.sqrt((to.X - a.X) ^ 2 + (to.Y - a.Y) ^ 2 + (to.Z - a.Z) ^ 2)
            local got = math.sqrt((l.X - a.X) ^ 2 + (l.Y - a.Y) ^ 2 + (l.Z - a.Z) ^ 2)
            if all > 1 and got < all - 5 then want = math.max(0.25, got / all) end
            if all > 1 and got / all < 0.25 then      -- a wall right behind the Zoi: up along it and look down, rather than through it
                want = math.max(0.06, (got - 12) / all)
                local x, y = a.X + (to.X - a.X) * want, a.Y + (to.Y - a.Y) * want
                b:K2_SetActorLocation(UE.FVector(x, y, l.Z), false, nil, true)
                b:K2_SetActorLocation(UE.FVector(x, y, from.Z + 380), true, UE.FHitResult(), false)
                lift = math.max(0, b:K2_GetActorLocation().Z - 12 - from.Z - (to.Z - from.Z) * want)
            end
        end)
        if not ok then shared.ball = false; say("camera ball FAILED " .. tostring(e)) end
    end
    if want < 1 then shared.stop = shared.stop or time else shared.stop = nil end
    if want < 1 and time < shared.stop + 0.07 then want = math.max(want, shared.part or 1) end
    local now = shared.part or 1
    now = now + (want - now) * (want < now and 0.4 or 0.04)
    if math.abs(want - now) < 0.01 then now = want end
    if (now < 0.98) ~= (shared.parttold or false) then shared.parttold = now < 0.98; say(string.format("camera %s %.2f", shared.parttold and "closer" or "back out", want)) end
    shared.part = now
    shared.liftto = lift
    shared.lift = (shared.lift or 0) + ((shared.liftto or 0) - (shared.lift or 0)) * 0.12
    if shared.lift < 1 then shared.lift = 0 end
    return now, shared.lift
end

function shared.signpost()
    local d = shared.unit()
    for n, w in pairs(shared.signs) do
        local ok = pcall(function()
            local px, vp = UE.FVector2D(0, 0), UE.FVector2D(0, 0)
            local g = w:GetCachedGeometry()
            local a, b = UE.USlateBlueprintLibrary.LocalToViewport(world, g, UE.FVector2D(0, 0), px, vp)
            local o = type(b) == "userdata" and b or vp
            local right = (o.X + UE.USlateBlueprintLibrary.GetLocalSize(g).X) * d
            local show = right < 1290 and 1 or 0
            if w:GetRenderOpacity() ~= show then w:SetRenderOpacity(show); w:SetRenderScale(UE.FVector2D(show, show)) end      -- its frame shows even when faded out
        end)
        if not ok then shared.signs[n] = nil end
    end
end
-- the circles on things player 1 can use are drawn for the whole screen: those beyond the middle would lie in player 2's picture
function shared.circles(on)
    local c = shared.marks
    local d = shared.unit()
    local function one(w)
        local show, x = 1, 0
        if on then
            local px, vp = UE.FVector2D(0, 0), UE.FVector2D(0, 0)
            local g = w:GetCachedGeometry()
            local size = UE.USlateBlueprintLibrary.GetLocalSize(g)
            local a, b = UE.USlateBlueprintLibrary.LocalToViewport(world, g, UE.FVector2D(size.X / 2, size.Y / 2), px, vp)
            local o = type(b) == "userdata" and b or vp
            x = o.X * d
            if x > 1262 then show = 0 end
        end
        local name = w:GetName()
        if c.seen[name] ~= show then c.seen[name] = show; w.WidgetTree.RootWidget:SetRenderScale(UE.FVector2D(show, show)) end      -- the inside: the game keeps setting the size of the outside
    end
    local box = c.w.BW_Canvas
    local n = box:GetChildrenCount()
    for i = 0, n - 1 do pcall(one, box:GetChildAt(i)) end
    if c.told ~= n then c.told = n; say("circles of player 1: " .. n) end
    if not on then shared.marks = nil end
end
function shared.keepopen()      -- the game closes our page when it loads another save: open it again
    local ok, m, d = inzoi.cli.execute("uimod.list")
    if ok and not ((m or "") .. (d or "")):find("CouchProbe_C0C0C001", 1, true) then
        ok, m = inzoi.cli.execute("uimod.mount mod_id=CouchProbe_C0C0C001")
        say("our page was closed, opened again: " .. tostring(ok) .. " " .. tostring(m))
    end
end
function M.on_begin() say("started"); end
function M.on_tick(a, b)
    local dt = type(a) == "number" and a or type(b) == "number" and b or 0
    time, frames, spent = time + dt, frames + 1, spent + dt
    if spent > 1 then say(string.format("%.0f pictures a second", frames / spent)); frames, spent = 0, 0 end
    if cam and not pcall(function() return cam:K2_GetActorLocation().X end) then leave("another save is loading") end
    if shared.lost then menu, house, opened, lists, shared.lost = nil, nil, {}, false, nil end      -- the house belonged to the world that is gone
    if pc2 and house then try("sort", shared.sort) end
    if shared.waits and not pc2 then shared.knock() end
    if time > nextlook then
        nextlook = time + 0.25
        if shared.notice and one then      -- counts only while somebody can see it
            shared.notice.rest = shared.notice.rest - 0.25
            if shared.notice.rest <= 0 then shared.notice = nil end
            if not pc2 or not shared.notice then shared.paint(pc2 ~= nil) end
        end
        if shared.alive then shared.alive() end
        local _, _, s = inzoi.cli.execute("game.get_state")
        s = s or ""
        shared.phase = s:match('"phase":"([^"]*)"')
        shared.loading = s:find('"loading":true', 1, true) ~= nil
        watch(tonumber(s:match('"possessed_entity_id":(%-?%d+)')))
        if s:find('"phase":"in_game"', 1, true) and s:find('"loading":false', 1, true) then ready = ready + 1
        elseif pc2 and shared.phase == "in_game" then      -- only the streets around player 1 are being fetched: both keep playing
            if not shared.fetching then say("fetching the surroundings") end
        elseif pc2 and shared.phase == "map_view" and shared.theirs() then shared.takepage("Subway map")      -- their Zoi is at a station and the map asks where to
        else if pc2 then leave("the game is loading"); shared.quick = not shared.lost end; ready = 0 end
        shared.fetching = shared.loading and shared.phase == "in_game"
        if ready > 2 and time > nextfind then nextfind = time + 1; people(); if two then body2 = find(two) end end
        if shared.turn then shared.turning()
        else
            local a, b, c
            if shared.phase == "in_game" then a, b, c = big() end
            shared.big = c
            if (b == "Smartphone") ~= (shared.phone == true) then shared.phone = b == "Smartphone"; paint(pc2 ~= nil) end      -- player 1's phone covers their panel
            if shared.big and pc2 then
                if shared.theirs() then shared.takepage(shared.big) else leave("player 1 opened " .. shared.big) end
            end
            if ready >= (shared.quick and 2 or 12) and #family > 0 and not pc2 and not refused and not shared.big and not shared.goback then
                if shared.here then join() else try("invitation", shared.invite) end
            end
        end
        if pc2 and body2 then mark(body2, true) end
        if pc2 then
            tick = tick + 1
            try("picture guard", shared.plainguard)
            if tick % 4 == 1 then facts() end
            if time > (shared.openat or 0) then shared.openat = time + 5; shared.keepopen() end
            if tick % 4 == 2 then shared.spare() end
            if tick % 12 == 7 then shared.smartkeep(); shared.empty() end
            if time > 4 and time > (shared.nohouse or 0) then 
                local ok, e = pcall(function() shared.floors(true); shared.walls() end)
                if not ok then      -- a part of the house was taken away: start again
                    say("floors FAILED " .. tostring(e)); shared.nohouse = time + 2; try("floors off", function() shared.floors(false) end); house = nil
                end
            end
            if tick % 4 == 1 and not shared.turn then shared.meet() end
            if tick % 8 == 3 then ask("near " .. one, function(d) shared.apart = d and d:find("^awake") ~= nil; if d ~= shared.neartold then shared.neartold = d; say("near " .. tostring(d)) end end, two) end
            if tick % 2 == 0 then try("windows", function() windows(true) end) end
            if menu and menu.near and #menu.rows == 0 then shared.lookround() end      -- somebody may have come by
            if not menu and not shared.card then look() end
            if shared.card then shared.cardtick() end
            paint(not shared.drama)      -- not over the game's own picture cards
        end
    end
    if not shared.padsok and shared.zoi and not shared.turn and shared.phase == "in_game" then shared.padsok = true; pads(0, true) end      -- after a reload in the middle of a turn
    if pc2 and not shared.turn and time > 2 then try("aim", function() shared.aim(true) end) end
    if pc2 and shared.signs and not shared.turn and frames % 2 == 0 then try("signs", shared.signpost) end
    if pc2 and shared.marks and not shared.turn then try("circles", function() shared.circles(true) end) end
    if pc2 and shared.item and not shared.turn then try("item card", shared.itemfit) end
    if pc2 and shared.people and not shared.turn then try("people list", shared.peoplefit) end
    if pc2 and shared.cat and not shared.turn then try("cat", shared.catfit) end
    if pc2 and shared.guide and not shared.turn then try("button list", function() shared.guidefit(true) end) end
    if pc2 and shared.mid then try("calm", function() shared.calm(not shared.turn) end) end
    if pc2 and (shared.lists or shared.info) and not shared.turn then try("slide", function() shared.slide(true) end) end
    if shared.building then try("undo", shared.undo) else shared.back = nil end
    if shared.inlist then try("first thing", shared.first) else shared.firsts = nil end
    if shared.turn and shared.turn.step == 3 then shared.follow(); try("click", shared.click) elseif not shared.turn and pc2 and time > 3 then
        if shared.drama then if not shared.root then toroot(true) end; shared.follow() else shared.apart2() end
    end
    if shared.zoi and time > 2 then try("gallery page", shared.gallery) end
    if shared.small and time > 3 then try("phone", shared.phoneback) end
    if pc2 and shared.class then try("school", function() shared.classtick() end) end
    if pc2 and cam then
        if shared.drama then menu = nil; for _, k in ipairs({ "Bottom", "Right", "Left", "Top" }) do held["Gamepad_FaceButton_" .. k] = down("Gamepad_FaceButton_" .. k) end
        else play(math.min(dt, 0.1)) end
        turnmap()
    end
end
function M.on_end()
    if shared.zoi and shared.phase == "in_game" then pads(0, true) end      -- also in the middle of player 2's turn: player 1 must get the game back
    if shared.turn and shared.turn.back then ask("entity.possess entity_id=" .. shared.turn.back) end
    leave("the mod is unloaded"); say("ended")
end
return M
