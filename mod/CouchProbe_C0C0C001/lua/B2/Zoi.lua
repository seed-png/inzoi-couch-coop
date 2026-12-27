-- Runs a game command for the picture side and sends the answer back. Content: "number command line".
local M = {}
local known = {}      -- every Zoi in the city by number, near or far
-- the game's own route to its list of everybody; the other one keeps pointing at the old world after a save is loaded
local function manager() return inzoi.getB2Manager("FB2EntityManager") end
local lastwhy = ""
local function zoi(id)      -- a loaded save makes new Zois under the same numbers: never hand out one that is gone
    id = tonumber(id)
    local z = id and known[id]
    if z and pcall(function() return z:GetLocation().X end) then return z end
    local ok, new = pcall(function() return manager():FindCharacter(INZOI.FB1EntityId(id)) end)
    if not (ok and new) then      -- after a load the game does not find some by number: go through everybody
        local n, ids = 0, {}
        local ok2, e = pcall(function()
            for _, c in pairs(manager():GetAllEntities(INZOI.EB2EntityType.Character)) do
                n = n + 1
                local v = c:GetEntityId().Value
                if n < 6 then ids[#ids + 1] = tostring(v) end
                if tonumber(v) == id then new = c; ok = true end
            end
        end)
        lastwhy = tostring(new) .. " of " .. n .. " " .. table.concat(ids, " ") .. " " .. tostring(ok2) .. " " .. tostring(e)
    end
    known[id or 0] = ok and new or nil
    return known[id or 0]
end

-- The game only builds what is near player 1. While player 2 is far away, the closest people and things around them are asked for by name.
-- Nothing here runs unless player 2 has joined and is far from player 1.
local FAR, PEOPLE, THINGS = 6000, { 3500, 20 }, { 2500, 300 }      -- { reach in cm, most at once }
local awake, asked = {}, nil      -- number -> entity we asked for; the Zoi it is for
local function release(keep)
    local n = 0
    for id, e in pairs(awake) do
        if not (keep and keep[id]) then pcall(function() e:SetForceSimulationLevelOfDetailZero(false) end); awake[id] = nil; n = n + 1 end
    end
    if not keep then asked = nil end
    return n
end
local function near(who, first)
    local l = who:GetLocation()
    local o = first and first:GetLocation()
    if not o or (l.X - o.X) ^ 2 + (l.Y - o.Y) ^ 2 < FAR ^ 2 then return "together, released " .. release() end
    asked = who:GetEntityId().Value
    local keep, added, seen, again = {}, 0, 0, 0
    local list = manager()
    for _, want in ipairs({ { INZOI.EB2EntityType.Character, PEOPLE }, { INZOI.EB2EntityType.GameObject, THINGS } }) do
        local reach, most, found, his = want[2][1], want[2][2], {}, {}
        for _, e in pairs(list:GetAllEntities(want[1])) do
            seen = seen + 1
            pcall(function()
                local p = e:GetLocation()
                local d = (p.X - l.X) ^ 2 + (p.Y - l.Y) ^ 2
                if d < reach ^ 2 then found[#found + 1] = { d, e } end
                d = (p.X - o.X) ^ 2 + (p.Y - o.Y) ^ 2      -- the game empties the house around player 1 when player 2 walks out of it
                if d < reach ^ 2 then his[#his + 1] = { d, e } end
            end)
        end
        for _, near in ipairs({ found, his }) do
            table.sort(near, function(a, b) return a[1] < b[1] end)
            for k = 1, math.min(#near, most) do
                local e = near[k][2]; local id = e:GetEntityId().Value
                if awake[id] then keep[id] = true
                elseif not e:IsForceSimulationLevelOfDetailZero() then      -- leave alone what the game itself keeps awake
                    e:SetForceSimulationLevelOfDetailZero(true); awake[id] = e; keep[id] = true; added = added + 1
                else      -- marked by an earlier copy of this mod, the game may have hidden it since: mark it again
                    e:SetForceSimulationLevelOfDetailZero(false); e:SetForceSimulationLevelOfDetailZero(true); awake[id] = e; keep[id] = true; again = again + 1
                end
            end
        end
    end
    local gone, now = release(keep), 0
    for _ in pairs(awake) do now = now + 1 end
    return string.format("awake %d, new %d, again %d, released %d, looked at %d", now, added, again, gone, seen)
end
-- the Zoi can be gone by the time the answer is ready (another save is loading): then nobody needs it any more
local function answer(owner, text) pcall(function() inzoi.message.send_to_client(owner:GetEntityId(), "couch_answer", text) end) end
function M.on_begin(self, owner) pcall(function() self.id = owner:GetEntityId().Value; known[self.id] = owner end) end
-- after a load the new Zois arrive before the old ones with the same numbers go, and the game uses the same "self" for both:
-- so nothing is forgotten here, zoi() looks whether an entry is still alive when it is needed
function M.on_end(self) if self.id then awake[self.id] = nil; if self.id == asked then pcall(release) end end end
function M.on_lua_message(self, owner, kind, content)
    kind = tostring(kind)
    if kind == "couch_draw" then pcall(function() inzoi.message.send_to_client(owner:GetEntityId(), "couch_ui", content) end); return end
    if kind ~= "couch_ask" then return end
    local n, cmd = tostring(content):match("^(%d+) (.*)$")
    if not n then return end
    pcall(function() known[owner:GetEntityId().Value] = owner end)      -- whoever hears this is certainly the living one
    local whom, rest = cmd:match("^@(%d+) (.*)$")
    local who = owner
    if whom then who, cmd = zoi(whom), rest end
    if not who then answer(owner, n .. " 0 no such Zoi " .. tostring(whom) .. " " .. lastwhy); return end
    if cmd == "where" then
        local ok, l = pcall(function() local l = who:GetLocation(); return string.format("%.0f,%.0f,%.0f", l.X, l.Y, l.Z) end)
        answer(owner, n .. (ok and " 1 " or " 0 ") .. tostring(l)); return
    end
    if cmd == "people" then      -- who stands within nine metres, on the same floor, closest first
        local ok, r = pcall(function()
            local l, me, t = who:GetLocation(), who:GetEntityId().Value, {}
            for _, e in pairs(manager():GetAllEntities(INZOI.EB2EntityType.Character)) do pcall(function()
                local p = e:GetLocation()
                local d = (p.X - l.X) ^ 2 + (p.Y - l.Y) ^ 2
                if d < 900 ^ 2 and math.abs(p.Z - l.Z) < 200 and e:GetEntityId().Value ~= me then t[#t + 1] = { d, string.format("%s,%.0f,%.0f,%.0f", tostring(e:GetEntityId().Value), p.X, p.Y, p.Z) } end
            end) end
            table.sort(t, function(a, b) return a[1] < b[1] end)
            local out = {}
            for k = 1, math.min(#t, 12) do out[k] = t[k][2] end
            return table.concat(out, ";")
        end)
        answer(owner, n .. (ok and " 1 " or " 0 ") .. tostring(r)); return
    end
    local first = cmd:match("^near (%d+)$")
    if first or cmd == "alone" then
        local ok, r = pcall(function() return first and near(who, zoi(first)) or "released " .. release() end)
        if not ok then pcall(release) end
        answer(owner, n .. (ok and " 1 " or " 0 ") .. tostring(r)); return
    end
    local free = cmd:match("^free ?(%a*)$")
    if free then      -- free will as the game's own switch has it ("autonomy.set_enable" only tells whether a Zoi could act by itself this moment)
        local ok, r = pcall(function()
            if free ~= "" then
                who:GetComponent(inzoi.EB2ComponentType.Autonomy):SendAutonomyEnablePacket(free == "on", false)
            end
            return tostring(who:GetAutonomyOption().AutonomyEnable.Value)
        end)
        answer(owner, n .. (ok and " 1 " or " 0 ") .. tostring(r)); return
    end
    if cmd == "mood" then      -- this Zoi's own mood effects
        local out = {}
        local ok, e = pcall(function()
            local c = who:GetComponent(inzoi.EB2ComponentType.Buff)
            local all = c.Buffs
            local function add(b)
                if not b.HiddenFromUI then out[#out + 1] = string.format("%s|%s|%s|%s|%s|%s", b.Id, b.EmotionId, tostring(b.IsInfinite), tostring(b.Duration), tostring(b.ReduceTick), tostring(b.StartTime)) end
            end
            for _, b in pairs(all) do add(b) end
        end)
        answer(owner, n .. (ok and " 1 " or " 0 ") .. (ok and table.concat(out, ";") or tostring(e)))
        return
    end
    local ok, msg, data = inzoi.cli.execute(cmd)
    answer(owner, n .. (ok and " 1 " or " 0 ") .. (ok and data or msg or ""))
end
return M
