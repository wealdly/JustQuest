-- Run in Lua 5.1: loadfile(thisFile)(justQuestRoot).
local root = ...
assert(root, "Pass the JustQuest addon root")

local TIERED_ENTRANCE = 79

local function Context()
    local c = { now = 100, timers = {}, entered = {}, entranceType = 1, shown = true }
    local e = setmetatable({}, { __index = _G })
    local modules, ns = {}, { Core = {} }
    e._G = e
    e.GetTime = function() return c.now end
    e.Enum = {
        PlayerInteractionType = { TieredEntrance = TIERED_ENTRANCE },
        TieredEntranceType = { Delve = 1, Lairs = 2 },
    }
    e.CreateFrame = function()
        return {
            RegisterEvent = function() end,
            SetScript = function(_, _, fn) c.onEvent = fn end,
        }
    end
    e.C_DelvesUI = {
        GetTieredEntranceType = function() return c.entranceType end,
        HasActiveDelve = function() return c.activeDelve == true end,
        SelectDelveEntranceTier = function(tier) table.insert(c.entered, tier) end,
    }
    c.picker = {
        tierInfos = {
            { tier = 1, unlocked = true },
            { tier = 2, unlocked = true },
            { tier = 3, unlocked = true },
            { tier = 4, unlocked = false },
        },
        IsVisible = function() return c.shown end,
        GetTierInfos = function(self) return self.tierInfos end,
        GetSelectedTierInfo = function(self) return self.selectedTierInfo end,
        SetSelectedTierInfo = function(self, info) self.selectedTierInfo = info end,
        CanEnterDelve = function(self) return c.canEnter ~= false and self.selectedTierInfo ~= nil end,
    }
    e.DelvesDifficultyPickerFrame = c.picker
    c.config = { enabled = true, delve = { autoTier = true, autoEnter = true, preferredTier = 3 } }
    ns.Core.ModuleGetter = function(name) return function() return modules[name] end end
    ns.Core.RegisterModule = function(name, mod) modules[name] = mod end
    modules.Config = { Get = function(group, key)
        if group == nil then return c.config[key] end
        return c.config[group][key]
    end }
    modules.Services = {
        Debug = function() end,
        ShouldAutomate = function() return true end,
        SafeCall = function(fn, ...) return pcall(fn, ...) end,
        CancelScheduled = function(key) c.timers[key] = nil end,
        ScheduleOnce = function(key, _, fn) c.timers[key] = fn end,
    }
    local chunk = assert(loadfile(root .. "\\Engines\\DelveEngine.lua"))
    setfenv(chunk, e)
    c.engine, c.env = chunk("JustQuest", ns), e
    function c:Fire(event, arg1) self.onEvent(nil, event, arg1) end
    function c:Run(key)
        local fn = self.timers[key]
        self.timers[key] = nil
        if fn then fn() end
    end
    return c
end

-- Talking to a delve entrance opens the picker through the interaction manager: the
-- preferred tier is preselected and, with autoEnter, entered through C_DelvesUI.
do
    local c = Context()
    c:Fire("GOSSIP_SHOW", "delves-difficulty-picker")
    assert(c.timers.delve_tier == nil, "the old gossip kit no longer drives the picker")
    c:Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", TIERED_ENTRANCE)
    c:Run("delve_tier")
    assert(c.picker.selectedTierInfo and c.picker.selectedTierInfo.tier == 3, "tier 3 should be preselected")
    c:Run("delve_enter")
    assert(#c.entered == 1 and c.entered[1] == 3, "should enter at tier 3")
end

-- Other interaction types are ignored.
do
    local c = Context()
    c:Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 1)
    assert(c.timers.delve_tier == nil, "only the tiered entrance should schedule a tier pick")
end

-- A locked tier is never selected or entered.
do
    local c = Context()
    c.config.delve.preferredTier = 4
    c:Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", TIERED_ENTRANCE)
    c:Run("delve_tier")
    assert(c.picker.selectedTierInfo == nil, "a locked tier must not be selected")
    assert(c.timers.delve_enter == nil and #c.entered == 0, "a locked tier must not be entered")
end

-- Lairs (or anything not a delve) is left alone: a tier preference is not consent to queue.
do
    local c = Context()
    c.entranceType = 2
    c:Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", TIERED_ENTRANCE)
    c:Run("delve_tier")
    assert(c.picker.selectedTierInfo == nil and #c.entered == 0, "Lairs must not be touched")
end

-- Closing the picker cancels a pending enter.
do
    local c = Context()
    c:Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", TIERED_ENTRANCE)
    c:Run("delve_tier")
    assert(c.timers.delve_enter, "enter should be pending")
    c:Fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", TIERED_ENTRANCE)
    assert(c.timers.delve_enter == nil, "hiding the picker should cancel the enter")
end

-- The enter re-checks at fire time: a tier changed by hand, or a picker that won't allow
-- entry (party leader rules etc.), stops it.
do
    local c = Context()
    c:Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", TIERED_ENTRANCE)
    c:Run("delve_tier")
    c.picker.selectedTierInfo = c.picker.tierInfos[1]
    c:Run("delve_enter")
    assert(#c.entered == 0, "a tier changed by hand must not be overridden")

    c = Context()
    c.canEnter = false
    c:Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", TIERED_ENTRANCE)
    c:Run("delve_tier")
    c:Run("delve_enter")
    assert(#c.entered == 0, "must not enter when the picker would refuse")
end

-- An active run locks the picker to its own tier: neither select nor enter a different one.
do
    local c = Context()
    c.activeDelve = true
    c.picker.selectedTierInfo = { tier = 8, unlocked = true }
    c:Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", TIERED_ENTRANCE)
    c:Run("delve_tier")
    assert(c.picker.selectedTierInfo.tier == 8, "the active run's tier must not be replaced")
    assert(c.timers.delve_enter == nil and #c.entered == 0, "must not enter over an active run")

    c = Context()
    c.picker.Dropdown = { IsEnabled = function() return false end }
    c:Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", TIERED_ENTRANCE)
    c:Run("delve_tier")
    assert(c.picker.selectedTierInfo == nil and #c.entered == 0, "a greyed-out dropdown must not be overridden")

    -- A run that starts between the preselect and the enter also stops the enter.
    c = Context()
    c:Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", TIERED_ENTRANCE)
    c:Run("delve_tier")
    c.activeDelve = true
    c:Run("delve_enter")
    assert(#c.entered == 0, "the enter must re-check for an active run")
end

-- HasActiveDelve means the party has a run going, and stays true after stepping back out.
-- Outside the instance the delve-only power auto-take must not apply.
do
    local c = Context()
    c.activeDelve = true
    c.env.UnitPosition = function() return 0, 0, 0, 2664 end
    c.env.IsInInstance = function() return false, "none" end
    assert(not c.engine.IsInDelve(), "an active run seen from outside is not being in the delve")
    c.now = c.now + 2
    c.env.IsInInstance = function() return true, "scenario" end
    assert(c.engine.IsInDelve(), "inside the instance with a run active is")
end

print("DelveEngineFixes: ok")
