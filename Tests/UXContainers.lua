-- Run in Lua 5.1: loadfile(thisFile)(justQuestRoot).
local root = ...
assert(root, "Pass the JustQuest addon root")

local function Equal(actual, expected, label)
    assert(actual == expected, (label or "value")..": expected "..tostring(expected)..", got "..tostring(actual))
end

-- slots: list of { itemID, stackCount, refused }. A refused item is never consumed; any other
-- loses one from its stack per use unless c.lootWindow holds it open.
local function Context(slots)
    local c = { inCombat = false, frames = {}, now = 100, modules = {}, timers = {}, delays = {}, attempts = {}, confirmed = 0, bag = {} }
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
    e.InCombatLockdown = function() return c.inCombat end
    e.CreateFrame = function()
        local f = {}
        c.frames[#c.frames + 1] = f
        f.registered = {}
        function f:RegisterEvent(event) self.registered[event] = true end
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
        ValidateAutomationPreconditions = function() return not c.window end,
        HasInterferingFrame = function() return c.window end,
        FreeBagSlots = function() end,
        ScheduleOnce = function(key, delay, callback) c.timers[key], c.delays[key] = callback, delay end,
        ScheduleRepeating = function() end,
        CancelScheduled = function(key) c.timers[key] = nil end,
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
    c.engine.Initialize()
    -- The engine's event frame is the one it gave a handler; Config may create others first.
    function c:EventFrame()
        for i = #self.frames, 1, -1 do
            if self.frames[i].handler then return self.frames[i] end
        end
    end
    function c:Count(id)
        local n = 0
        for _, a in ipairs(self.attempts) do if a == id then n = n + 1 end end
        return n
    end
    return c
end

-- A box looted mid-fight is opened shortly after the fight, not left for the periodic scan.
do
    local c = Context({ { 600, 1 } })
    local frame = c:EventFrame()
    c.inCombat = true
    frame.handler(frame, "BAG_UPDATE_DELAYED")
    Equal(#c.attempts, 0, "nothing opens in combat")
    c.inCombat = false
    frame.handler(frame, "PLAYER_REGEN_ENABLED")
    Equal(#c.attempts, 0, "the scan waits a moment after combat")
    assert(c.timers.container_after_combat, "a post-combat scan is scheduled")
    c.timers.container_after_combat()
    Equal(#c.attempts, 1, "the box opens after combat")
end

-- Back in combat before the timer fires: still nothing opens, and the next fight's end retries.
do
    local c = Context({ { 600, 1 } })
    local frame = c:EventFrame()
    c.inCombat = true
    frame.handler(frame, "BAG_UPDATE_DELAYED")
    c.inCombat = false
    frame.handler(frame, "PLAYER_REGEN_ENABLED")
    c.inCombat = true
    c.timers.container_after_combat()
    Equal(#c.attempts, 0, "no open once combat starts again")
    c.timers.container_after_combat = nil
    c.inCombat = false
    frame.handler(frame, "PLAYER_REGEN_ENABLED")
    assert(c.timers.container_after_combat, "the interrupted post-combat scan is rescheduled")
    c.timers.container_after_combat()
    Equal(#c.attempts, 1, "the box opens after the second fight")
end

-- A box that arrives while a vendor, mailbox or trade is open is opened soon after it closes.
do
    for _, closing in ipairs({ "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", "TRADE_CLOSED" }) do
        local c = Context({ { 600, 1 } })
        local frame = c:EventFrame()
        assert(frame.registered[closing], closing .. " is listened for")
        c.window = "MerchantFrame"
        for _ = 1, 3 do frame.handler(frame, "BAG_UPDATE_DELAYED") end  -- a burst looks like sorting
        Equal(#c.attempts, 0, "nothing opens at the window")
        c.window = nil
        frame.handler(frame, closing)
        Equal(#c.attempts, 0, "nor the instant it closes")
        assert(c.timers.container_after_window, "a scan is scheduled")
        c.now = c.now + c.delays.container_after_window
        c.timers.container_after_window()
        Equal(#c.attempts, 1, "the box opens after " .. closing)
        c.timers.container_after_window = nil
        frame.handler(frame, closing)
        assert(c.timers.container_after_window == nil, "the next close has nothing to bring back")
    end
end

-- The last item of a burst lands just after the window closed: the scan waits the pause out.
do
    local c = Context({ { 600, 1 } })
    local frame = c:EventFrame()
    c.window = "MailFrame"
    for _ = 1, 3 do frame.handler(frame, "BAG_UPDATE_DELAYED") end
    c.window = nil
    frame.handler(frame, "PLAYER_INTERACTION_MANAGER_FRAME_HIDE")
    c.now = c.now + 0.4
    frame.handler(frame, "BAG_UPDATE_DELAYED")
    local scan = c.timers.container_after_window
    c.timers.container_after_window = nil
    c.now = c.now + 1.7
    scan()
    Equal(#c.attempts, 0, "still paused for sorting")
    assert(c.timers.container_after_window, "asked for again")
    c.now = c.now + c.delays.container_after_window
    c.timers.container_after_window()
    Equal(#c.attempts, 1, "the box opens once the bags are quiet")
end

-- Another vendor before the scan runs: still nothing opens, and that one's close brings it back.
do
    local c = Context({ { 600, 1 } })
    local frame = c:EventFrame()
    c.window = "MerchantFrame"
    frame.handler(frame, "BAG_UPDATE_DELAYED")
    frame.handler(frame, "PLAYER_INTERACTION_MANAGER_FRAME_HIDE")
    c.now = c.now + 3
    c.timers.container_after_window()
    Equal(#c.attempts, 0, "no open at the second window")
    c.timers.container_after_window, c.window = nil, nil
    frame.handler(frame, "PLAYER_INTERACTION_MANAGER_FRAME_HIDE")
    c.now = c.now + 3
    c.timers.container_after_window()
    Equal(#c.attempts, 1, "the box opens after the second one")
end

-- A window that held no scan back schedules none, and neither does turning JustQuest off.
do
    local c = Context({ { 600, 1 } })
    local frame = c:EventFrame()
    frame.handler(frame, "PLAYER_INTERACTION_MANAGER_FRAME_HIDE")
    assert(c.timers.container_after_window == nil, "every conversation ends with this event")
    c.window = "MerchantFrame"
    frame.handler(frame, "BAG_UPDATE_DELAYED")
    frame.handler(frame, "PLAYER_INTERACTION_MANAGER_FRAME_HIDE")
    c.engine.OnDisable()
    assert(c.timers.container_after_window == nil, "disabling cancels it")
    c.engine.Initialize()
    frame.handler(frame, "PLAYER_INTERACTION_MANAGER_FRAME_HIDE")
    assert(c.timers.container_after_window == nil, "and nothing is left over when it is back on")
end

-- A fight that skipped no scan schedules no post-combat scan.
do
    local c = Context({ { 600, 1 } })
    local frame = c:EventFrame()
    frame.handler(frame, "PLAYER_REGEN_ENABLED")
    Equal(c.timers.container_after_combat, nil, "no post-combat scan without a skipped one")
    -- Once the post-combat scan has run, the next fight's end does not repeat it.
    c.inCombat = true
    frame.handler(frame, "BAG_UPDATE_DELAYED")
    c.inCombat = false
    frame.handler(frame, "PLAYER_REGEN_ENABLED")
    c.timers.container_after_combat()
    c.timers.container_after_combat = nil
    frame.handler(frame, "PLAYER_REGEN_ENABLED")
    Equal(c.timers.container_after_combat, nil, "the skip is cleared once the scan runs")
end

-- Disabling the engine drops a pending post-combat scan.
do
    local c = Context({ { 600, 1 } })
    local frame = c:EventFrame()
    c.inCombat = true
    frame.handler(frame, "BAG_UPDATE_DELAYED")
    c.inCombat = false
    frame.handler(frame, "PLAYER_REGEN_ENABLED")
    assert(c.timers.container_after_combat, "a post-combat scan is scheduled")
    c.engine.OnDisable()
    Equal(c.timers.container_after_combat, nil, "post-combat scan cancelled on disable")
end

print("PASS: containers looted in combat open right after the fight")
