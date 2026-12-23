-- Run in Lua 5.1: loadfile(thisFile)(justQuestRoot).
local root = ...
assert(root, "Pass the JustQuest addon root")

-- A frame stub: unknown methods are no-ops returning another stub, and only what the
-- quick-exit flow reads back is modelled (shown, alpha, mouse, events, scripts, focus).
local function NewFrame(name)
    local f = { shown = true, alpha = 1, mouse = true, scripts = {}, hooks = {}, events = {}, name = name }
    local methods = {}
    function methods:Show() self.shown = true end
    function methods:Hide() self.shown = false end
    function methods:IsShown() return self.shown end
    function methods:SetAlpha(a) self.alpha = a end
    function methods:GetAlpha() return self.alpha end
    function methods:EnableMouse(v) self.mouse = v and true or false end
    function methods:IsMouseEnabled() return self.mouse end
    function methods:IsEnabled() return true end
    function methods:SetScript(k, fn) self.scripts[k] = fn end
    function methods:HookScript(k, fn) self.hooks[k] = fn end
    function methods:RegisterEvent(e) self.events[e] = true end
    function methods:UnregisterAllEvents() self.events = {} end
    function methods:IsEventRegistered(e) return self.events[e] and true or false end
    function methods:SetFocus() self.focused = true end
    function methods:ClearFocus() self.focused = false end
    -- Only method-shaped names fall back to a no-op, so child fields the code probes
    -- (PrivateGroup, jqGlow, ...) read as absent.
    return setmetatable(f, { __index = function(_, k)
        if methods[k] then return methods[k] end
        if type(k) == "string" and (k:match("^Set") or k:match("^Create") or k:match("^Register")
            or k:match("^Clear") or k:match("^Start") or k:match("^Stop") or k == "Play"
            or k:match("^Get") or k:match("^Is")) then
            return function() return NewFrame() end
        end
        return nil
    end })
end

local function Context(opts)
    opts = opts or {}
    local c = { now = 0, timers = {}, frames = {}, left = 0, combat = false, activeEntry = false, leaves = 0, logs = {} }
    local e = setmetatable({}, { __index = _G })
    e._G = e
    e.UIParent = NewFrame("UIParent")
    e.GameTooltip = NewFrame("GameTooltip")
    e.Enum = opts.noPlaystyles and {} or { LFGEntryGeneralPlaystyle = { Learning = 1 } }
    e.CreateFrame = function(_, name)
        local f = NewFrame(name)
        table.insert(c.frames, f)
        if name == "JustQuestQuickExitButton" then
            c.button = f
            f.GetCenter = function() if c.center then return c.center[1], c.center[2] end end
        end
        return f
    end
    e.InCombatLockdown = function() return c.combat end
    e.IsInInstance = function() return true, "party" end
    e.IsInGroup = function() return false end
    e.IsInRaid = function() return false end
    e.GetNumGroupMembers = function() return 0 end
    e.GetTime = function() return c.now end
    e.ResetInstances = function() end
    e.HideUIPanel = function(f) f:Hide() end

    local entry = NewFrame("EntryCreation")
    entry.Name = NewFrame("Name")
    entry.WorkingCover = NewFrame("WorkingCover")
    entry.WorkingCover.shown = false
    entry.ListGroupButton = NewFrame("ListGroupButton")
    entry.ListGroupButton.Click = function()
        -- Blizzard shows WorkingCover only when CreateListing accepted the request.
        if opts.listingAccepted then
            entry.WorkingCover:Show()
        end
    end
    c.entry = entry
    e.PVEFrame = NewFrame("PVEFrame")
    e.PVEFrame.shown = false
    e.LFGListFrame = { CategorySelection = NewFrame(), EntryCreation = entry, baseFilters = 0 }
    e.PVEFrame_ShowFrame = function() e.PVEFrame:Show() end
    e.LFGListCategorySelection_SelectCategory = function() end
    e.LFGListEntryCreation_Show = function(ec) ec.Name:SetFocus() end
    e.LFGListEntryCreation_OnPlayStyleSelectedInternal = function(_, style) c.playstyle = style or "none" end
    e.LFGListEntryCreation_UpdateValidState = function() end
    e.C_LFGList = { HasActiveEntryInfo = function() return c.activeEntry end }
    e.C_PartyInfo = { LeaveParty = function() c.left = c.left + 1 end }
    c.env = e

    local timers = {}
    local services = {
        Debug = function(_, text) c.logs[#c.logs + 1] = text end,
        IsAutomationEnabled = function() return true end,
        LeaveInstance = function() c.leaves = c.leaves + 1 return false, "solo" end,
        IsUnfinishedDelve = function() return opts.unfinishedDelve == true end,
    }
    function services.CancelScheduled(key)
        if timers[key] then timers[key].cancelled = true end
        timers[key] = nil
    end
    function services.ScheduleOnce(key, delay, fn)
        services.CancelScheduled(key)
        local t = { at = c.now + delay, fn = fn }
        timers[key] = t
        table.insert(c.timers, t)
    end
    services.ScheduleRepeating = function() end
    local store = {}
    local config = {
        Get = function(section, key) return store[tostring(section) .. "." .. key] end,
        Set = function(section, key, v) store[tostring(section) .. "." .. key] = v end,
    }
    store["lfgQuickExit.positionInitialized"] = not opts.unplaced or nil
    c.store = store

    local module
    local ns = { Core = {
        RegisterModule = function(_, m) module = m end,
        RegisterEvent = function(frame, event) frame:RegisterEvent(event) return true end,
        GetModule = function(n) return (n == "Services" and services) or (n == "Config" and config) or nil end,
        ModuleGetter = function(n) return function() return n == "Config" and config or nil end end,
    } }
    local chunk = assert(loadfile(root .. "\\Interface\\LFGQuickStart.lua"))
    setfenv(chunk, e)
    chunk("JustQuest", ns)
    module.Initialize()

    function c:Advance(dt)
        local target = self.now + dt
        while true do
            local nextT
            for _, t in ipairs(self.timers) do
                if not t.cancelled and not t.done and t.at <= target and (not nextT or t.at < nextT.at) then
                    nextT = t
                end
            end
            if not nextT then break end
            self.now = nextT.at
            nextT.done = true
            nextT.fn()
        end
        self.now = target
    end
    function c:Fire(event)
        for _, f in ipairs(self.frames) do
            if f.events[event] and f.scripts.OnEvent then
                f.scripts.OnEvent(f, event)
            end
        end
    end
    function c:Down() self.button.hooks.OnMouseDown(self.button, "LeftButton") end
    function c:Up() self.button.hooks.OnMouseUp(self.button, "LeftButton") end
    return c
end

-- Silence the result messages the flow prints.
local realPrint = print
local function Quiet(fn)
    print = function() end
    local ok, err = pcall(fn)
    print = realPrint
    assert(ok, err)
end

local count = 0
local function Test(name, fn)
    Quiet(fn)
    count = count + 1
end

local function AssertRestored(c)
    local pve = c.env.PVEFrame
    assert(pve.alpha == 1, "Group Finder left invisible")
    assert(pve.mouse, "Group Finder left unclickable")
end

Test("button hidden between mouse-down and mouse-up disarms the leave listener", function()
    local c = Context({ listingAccepted = true })
    c:Down()
    assert(c.env.PVEFrame.alpha == 0, "mouse-down did not prepare the listing")
    c.combat = true
    c:Fire("PLAYER_REGEN_DISABLED")
    c:Up()
    AssertRestored(c)
    assert(not c.entry.Name.focused, "invisible name box kept keyboard focus")
    -- Later the player lists or joins a listed group: they must not be pulled out of it.
    c.activeEntry = true
    c:Fire("LFG_LIST_ACTIVE_ENTRY_UPDATE")
    c:Advance(30)
    assert(c.left == 0, "stale listener left an unrelated group")
end)

Test("listing refused without an event fails at once and disarms", function()
    local c = Context({ listingAccepted = false })
    c:Down()
    c:Up()
    AssertRestored(c)
    c.activeEntry = true
    c:Fire("LFG_LIST_ACTIVE_ENTRY_UPDATE")
    c:Advance(30)
    assert(c.left == 0, "stale listener left an unrelated group")
end)

Test("accepted listing that never shows up times out and disarms", function()
    local c = Context({ listingAccepted = true })
    c:Down()
    c:Up()
    c:Advance(11)
    AssertRestored(c)
    c.activeEntry = true
    c:Fire("LFG_LIST_ACTIVE_ENTRY_UPDATE")
    c:Advance(30)
    assert(c.left == 0, "stale listener left an unrelated group")
end)

Test("listing that goes up still leaves the party once", function()
    local c = Context({ listingAccepted = true })
    c:Down()
    c:Up()
    c:Advance(1)
    c.activeEntry = true
    c:Fire("LFG_LIST_ACTIVE_ENTRY_UPDATE")
    c:Advance(30)
    assert(c.left == 1, "expected exactly one LeaveParty, got " .. c.left)
    AssertRestored(c)
end)

Test("without the playstyle enum the exit still lists and leaves", function()
    local c = Context({ listingAccepted = true })
    c:Down()
    assert(c.playstyle == 1, "the playstyle is set when the client has it")
    c = Context({ listingAccepted = true, noPlaystyles = true })
    c:Down()
    assert(c.playstyle == nil, "no playstyle call without a value")
    assert(table.concat(c.logs, "\n"):find("Playstyle unavailable", 1, true), "the skipped step is logged")
    c:Up()
    c.activeEntry = true
    c:Fire("LFG_LIST_ACTIVE_ENTRY_UPDATE")
    c:Advance(1)
    assert(c.left == 1, "expected exactly one LeaveParty, got " .. c.left)
end)

Test("a second click that fails to open leaves the first click's listing armed", function()
    local c = Context({ listingAccepted = true })
    c:Down()
    c:Up()
    c.env.PVEFrame_ShowFrame = function() error("cannot open") end
    c:Down()
    AssertRestored(c)
    c.activeEntry = true
    c:Fire("LFG_LIST_ACTIVE_ENTRY_UPDATE")
    c:Advance(1)
    assert(c.left == 1, "expected exactly one LeaveParty, got " .. c.left)
end)

Test("unfinished delve stops with a message and opens no leave path", function()
    local c = Context({ listingAccepted = true, unfinishedDelve = true })
    local printed = {}
    print = function(text) printed[#printed + 1] = tostring(text) end
    c:Down()
    c:Up()
    c:Advance(30)
    print = function() end
    assert(c.leaves == 0, "LeaveInstance was called")
    assert(not c.env.PVEFrame.shown, "the group finder listing was opened")
    assert(c.left == 0, "the party was left")
    local said = table.concat(printed, "\n")
    assert(said:find("Finish the delve or use your hearthstone to leave.", 1, true), "no message: " .. said)
end)

Test("the first placement is retried until the button has a position", function()
    local c = Context({ unplaced = true })
    c.env.UIParent.GetWidth = function() return 1000 end
    c.env.UIParent.GetHeight = function() return 600 end
    local flag = "lfgQuickExit.positionInitialized"
    assert(c.store[flag] == nil, "marked as placed with no position to save")
    c.center = { 700, 200 }
    c:Fire("GROUP_ROSTER_UPDATE")
    assert(c.store["lfgQuickExit.buttonX"] == 200 and c.store["lfgQuickExit.buttonY"] == -100, "the position is not saved")
    assert(c.store[flag] == true, "the button is not marked as placed")
end)

print(string.format("%d LFG quick-exit tests passed", count))
return count
