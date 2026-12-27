local M = {}
local shared = require("Shared")
function M.on_begin(self, owner)
    shared.zoi = owner
    shared.list = shared.list or {}
    shared.list[self] = owner
end
function M.on_lua_message(self, owner, kind, content)
    if tostring(kind) == "couch_answer" and shared.answer then shared.answer(tostring(content)) end
end
function M.on_end(self, owner)
    local was = shared.list and shared.list[self]
    if shared.list then shared.list[self] = nil end
    if was and was == shared.zoi then shared.alive(true) end
end
-- the mod reaches the world through one of the Zois; the game takes them away and brings them back, so another one takes over in time
function shared.alive(gone)
    if not gone and shared.zoi and pcall(function() return shared.zoi:GetWorld():GetName() end) then return end
    shared.zoi = nil
    for k, z in pairs(shared.list or {}) do
        if pcall(function() return z:GetWorld():GetName() end) then shared.zoi = z; return end
    end
end
return M
