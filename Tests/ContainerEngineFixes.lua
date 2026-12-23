-- Run in Lua 5.1: loadfile(thisFile)(justQuestRoot).
local root = ...
assert(root, "Pass the JustQuest addon root")

local function Equal(actual, expected, label)
    assert(actual == expected, (label or "value")..": expected "..tostring(expected)..", got "..tostring(actual))
end

-- slots: list of { itemID, stackCount, refused }. A refused item is never consumed; any other
-- loses one from its stack per use unless c.lootWindow holds it open.
local function Context(slots)
    local c = { now = 100, modules = {}, timers = {}, attempts = {}, confirmed = 0, bag = {} }
    for i, s in ipairs(slots) do
        c.bag[i] = { itemID = s[1], stackCount = s[2], hasLoot = true, refused = s[3] }
    end
    local e = setmetatable({}, { __index = _G })
    e._G = e
    e.NUM_TOTAL_EQUIPPED_BAG_SLOTS = 4
    e.BACKPACK_CONTAINER = 0
    e.LOCKED = "Locked"
    e.SlashCmdList = {}
    e.wipe = function(t) for key in pairs(t) do t[key] = nil end return t end
    e.GetTime = function() return c.now end
    e.InCombatLockdown = function() return false end
    e.CreateFrame = function()
        local f = {}
        function f:RegisterEvent() end
        function f:UnregisterEvent() end
        function f:SetScript(_, handler) self.handler = handler end
        function f:UnregisterAllEvents() end
        return f
    end
    local function Copy(item)
        if not item then return nil end
        local t = {}
        for k, v in pairs(item) do t[k] = v end
        return t
    end
    e.C_Container = {
        GetContainerNumSlots = function(bag) return bag == 0 and #c.bag or 0 end,
        GetContainerItemInfo = function(bag, slot) return bag == 0 and Copy(c.bag[slot]) or nil end,
        GetContainerItemCooldown = function() return 0, 0 end,
        UseContainerItem = function(_, slot)
            local item = c.bag[slot]
            c.attempts[#c.attempts + 1] = item.itemID
            if item.refused or c.lootWindow then return end
            item.stackCount = item.stackCount - 1
            if item.stackCount == 0 then c.bag[slot] = false end
        end,
    }
    e.C_Item = { GetItemInfoInstant = function(id) return id, nil, nil, nil, nil, 15 end }
    local ns = { Core = {}, Database = { DANGEROUS_CONTAINERS = {} } }
    ns.Core.RegisterModule = function(name, module) c.modules[name] = module end
    ns.Core.GetModule = function(name) return c.modules[name] end
    ns.Core.ModuleGetter = function(name) return function() return c.modules[name] end end
    ns.Core.SetupEvents = function() end
    ns.Core.RegisterEvent = function(frame, event) frame:RegisterEvent(event) return true end
    local function Load(path)
        local chunk = assert(loadfile(root.."\\"..path))
        setfenv(chunk, e)
        return chunk("JustQuest", ns)
    end
    Load("Core\\Constants.lua")
    e.JustQuestDB = { profile = ns.Constants.DEFAULTS.profile }
    c.modules.Services = {
        Debug = function() end,
        ValidateAutomationPreconditions = function() return true end,
        HasInterferingFrame = function() end,
        FreeBagSlots = function() end,
        ScheduleOnce = function(key, _, callback) c.timers[key] = callback end,
        ScheduleRepeating = function() end,
        NoteAutomation = function() c.confirmed = c.confirmed + 1 end,
    }
    c.modules.SafetyEngine = {
        IsState = function(state) return state == "IDLE" end,
        IsBusy = function() return false end,
    }
    c.modules.GameData = { BagTooltipLines = function() return {} end }
    c.config = Load("Core\\Config.lua")
    c.config.Initialize()
    c.engine = Load("Engines\\ContainerEngine.lua")
    c.ns = ns
    c.engine.Initialize()
    function c:Count(id)
        local n = 0
        for _, a in ipairs(self.attempts) do if a == id then n = n + 1 end end
        return n
    end
    return c
end

-- A refused box keeps its retry cap while another stack keeps opening.
do
    local maxRetries = 3
    local c = Context({ { 500, 1, true }, { 600, 5 } })
    for _ = 1, 30 do
        c.now = c.now + 1.2
        local before = #c.attempts
        c.engine.OpenBagContainers()
        if #c.attempts > before and c.attempts[#c.attempts] == 600 then
            c.engine.OnItemLockChanged(0, 2)
        end
    end
    Equal(c:Count(600), 5, "the whole satchel stack opens")
    Equal(c.confirmed, 5, "each satchel open is credited")
    Equal(c:Count(500), maxRetries, "a refused box is tried no more than the retry cap")
end

-- A use the server refused still reports success, so only a consumed item is an open. More of the
-- same item landing in the stack, or the item merely locked by our own use, is not one.
do
    local c = Context({ { 600, 3, true } })
    c.engine.OpenBagContainers()
    Equal(#c.attempts, 1, "the box is tried")
    c.bag[1].stackCount = 5
    c.engine.OnItemLockChanged(0, 1)
    Equal(c.confirmed, 0, "a growing stack is not an open")
    Equal(#c.attempts, 1, "and does not start the next one")

    c = Context({ { 600, 1, true } })
    c.engine.OpenBagContainers()
    c.bag[1].isLocked = true
    c.engine.OnItemLockChanged(0, 1)
    Equal(c.confirmed, 0, "a lock on the unchanged item is not an open")
    Equal(#c.attempts, 1, "and does not start the next one")
end

-- Something else in the slot means the box is gone.
do
    local c = Context({ { 600, 1, true } })
    c.engine.OpenBagContainers()
    c.bag[1] = { itemID = 999, stackCount = 1 }
    c.engine.OnItemLockChanged(0, 1)
    Equal(c.confirmed, 1, "a different item in the slot counts as an open")
end

-- With the loot window up, the open is neither timed out nor charged, and nothing else starts.
do
    local c = Context({ { 600, 3 } })
    c.lootWindow = true
    c.engine.OpenBagContainers()
    Equal(#c.attempts, 1, "first box used")
    c.engine.OnLootOpened()
    c.now = c.now + 5
    c.engine.OpenBagContainers()
    Equal(#c.attempts, 1, "no other open while the loot window is up")
    -- Player takes the loot: the box is consumed, then the window closes.
    c.lootWindow = false
    c.bag[1].stackCount = 2
    c.engine.OnItemLockChanged(0, 1)
    Equal(c.confirmed, 1, "a looted box counts as opened")
    c.engine.OnLootClosed()
    Equal(#c.attempts, 2, "closing the window resumes the stack")
end

-- Closing the window with loot left is not a refusal, and the box is not reopened.
do
    local c = Context({ { 600, 3 } })
    c.lootWindow = true
    c.engine.OpenBagContainers()
    c.engine.OnLootOpened()
    c.now = c.now + 5
    c.lootWindow = false
    c.engine.OnLootClosed()
    c.now = c.now + 1.2
    c.timers.container_confirm()
    for _ = 1, 5 do
        c.now = c.now + 2
        c.engine.OpenBagContainers()
    end
    Equal(#c.attempts, 1, "a box closed with loot left is not popped open again")
    Equal(c.confirmed, 0, "nothing credited")
    c.bag[1].stackCount = 2  -- player emptied it by hand
    c.now = c.now + 2
    c.engine.OpenBagContainers()
    Equal(#c.attempts, 2, "the stack resumes once it changes")
end

-- A loot window closing reruns only a scan it held back (every corpse looted closes one).
do
    local c = Context({ { 600, 3 } })
    c.engine.OnLootOpened()
    c.engine.OnLootClosed()
    Equal(#c.attempts, 0, "closing a window that held nothing does not scan")
    c.engine.OnLootOpened()
    c.engine.OpenBagContainers()
    Equal(#c.attempts, 0, "held while the window is up")
    c.engine.OnLootClosed()
    Equal(#c.attempts, 1, "the held scan runs on close")
end

-- A scan dropped by a transient gate while the window is up (modifier held) is retried on close.
do
    local c = Context({ { 600, 3 } })
    c.engine.OnLootOpened()
    c.modules.Services.ValidateAutomationPreconditions = function() return false end
    c.engine.OpenBagContainers()
    c.modules.Services.ValidateAutomationPreconditions = function() return true end
    c.engine.OnLootClosed()
    Equal(#c.attempts, 1, "the dropped scan runs on close")
end

-- The confirm check after an open has to settle it even when the throttle is longer than the
-- check's delay, or the open stays "in flight" (blocking quest-item starts) until a later scan.
do
    local c = Context({ { 600, 3 } })
    c.ns.Constants.TIMING.CONTAINER_THROTTLE = 1.5
    c.engine.OpenBagContainers()
    Equal(#c.attempts, 1, "first box used")
    c.now = c.now + 1.1
    c.timers.container_confirm()
    Equal(c.confirmed, 1, "the open is settled by the confirm check")
end

-- Opening Delay and Timing Multiplier are gone: a value saved by an older version is ignored.
do
    local c = Context({ { 600, 1, true }, { 700, 1 } })
    c.config.Set("containers", "throttleDelay", 2.0)
    c.config.Set("advanced", "timingMultiplier", 2.0)
    c.engine.OpenBagContainers()
    Equal(#c.attempts, 1, "first box tried")
    c.now = c.now + 1.1
    c.engine.OpenBagContainers()
    Equal(#c.attempts, 2, "after a refusal the next box waits only the built-in delay")
end

print("PASS: container retry cap holds across other opens; loot window is not a refusal")
