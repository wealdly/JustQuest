-- Capture.lua - session recorder for /jq capture.
--
-- Records conversations, not log lines. A conversation automation handled is one TALK row; one
-- the player had to step into, that was slow, was left open-handed or broke also gets the menu
-- as JustQuest judged it (MENU) and the engine lines leading there (LOG). A detail already saved
-- is not saved again, so an hour of play stays readable. What automation does away from a dialog
-- (bag containers, tracker popups, power choices, delve tiers, movies, Quick Exit) gets one
-- OTHER row per event.
--
-- A toggle that stays on across /reload and logins until it is switched off. Rows go to the
-- JustQuestCapture saved variable, which the client writes on /reload or logout; read them with
-- tools/read_capture.py. Nothing runs, and no function is hooked, until it is first switched on;
-- while on it only reacts to events, it never polls, and it adds up its own cost.

local ADDON_NAME, JustQuest = ...

local Capture = {}

local GetServices     = JustQuest.Core.ModuleGetter("Services")
local GetGossipEngine = JustQuest.Core.ModuleGetter("GossipEngine")
local GetQuestEngine  = JustQuest.Core.ModuleGetter("QuestEngine")
local GetConfig       = JustQuest.Core.ModuleGetter("Config")

local LIMITS = {
    SESSIONS = 30,       -- one per login or /reload with something in it; the oldest goes first
    ROWS = 6000,         -- over all sessions, about a megabyte on disk
    DETAILS = 500,       -- remembered details; past this, one may be saved a second time
    RECENT = 150,        -- engine lines held in memory for the next detail or mark
    DETAIL_LINES = 40,   -- engine lines saved with one conversation
    MARK_LINES = 60,
    MARK_SECONDS = 30,
}
local SLOW_STEP = 1.0    -- seconds a window waited for JustQuest before a step counts as slow
local TALK_GAP = 2.5     -- seconds with no dialog open before a conversation is over

local session            -- the running capture, also the saved table
local startedAt = 0
local recent = {}        -- { t, text }: engine lines, newest last
local talk               -- the conversation in progress
local seenDetail = {}    -- detail key -> talk number that saved it
local seenCount = 0
local describing = false -- judging a menu for a row: its own engine lines are not evidence
local hooked = false
local eventFrame
local lastAction         -- the newest step, for what followed it
local lastWhy            -- { at, why }: the engines' newest reason for leaving a window alone

-- ============================================================
-- Rows
-- ============================================================

local function IsSecret(value) return GetServices().IsSecret(value) end

-- One plain line. A secret value can't be compared, joined or saved, so it is replaced whole.
local function Plain(value)
    if IsSecret(value) then return "<secret>" end
    local text = tostring(value)
    if text:find("|", 1, true) then
        text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]*:", ""):gsub("|r", "")
    end
    return (text:gsub("%s+", " "))
end

local function Clock() return GetTime() - startedAt end

-- Oldest sessions go first, then the running one's oldest tenth, so trimming is rare.
local function Trim()
    local sessions, total = JustQuestCapture.sessions, 0
    for _, saved in ipairs(sessions) do total = total + #saved.rows end
    while #sessions > 1 and (total > LIMITS.ROWS or #sessions > LIMITS.SESSIONS) do
        total = total - #table.remove(sessions, 1).rows
    end
    if total <= LIMITS.ROWS then return end
    local rows, drop = session.rows, math.ceil(LIMITS.ROWS / 10)
    local kept = #rows - drop
    for i = 1, kept do rows[i] = rows[i + drop] end
    for i = #rows, kept + 1, -1 do rows[i] = nil end
    session.dropped = session.dropped + drop
end

local rowsUntilTrim = 0
local function Row(kind, text)
    local rows = session.rows
    rowsUntilTrim = rowsUntilTrim - 1
    if rowsUntilTrim <= 0 then
        Trim()
        rowsUntilTrim = 100
    end
    if #text > 1000 then text = text:sub(1, 997) .. "..." end
    rows[#rows + 1] = string.format("%.2f %s %s", Clock(), kind, text)
end

local function Count(name) session.counts[name] = (session.counts[name] or 0) + 1 end

local function Remember(key, value)
    if seenCount >= LIMITS.DETAILS then seenDetail, seenCount = {}, 0 end
    seenDetail[key], seenCount = value, seenCount + 1
end

-- Runs fn protected and books its time: a recorder must neither break a conversation nor cost
-- frames unnoticed.
local function Booked(what, fn, ...)
    local began = debugprofilestop and debugprofilestop()
    local ok, problem = pcall(fn, ...)
    if not session then return end
    if began then
        local spent = debugprofilestop() - began
        session.ms = session.ms + spent
        if spent > session.maxMs then session.maxMs = spent end
    end
    if not ok then Row("ERROR", "capture " .. what .. ": " .. Plain(problem)) end
end

-- ============================================================
-- Conversations
-- ============================================================

local function Lists()
    local services = GetServices()
    local api = C_GossipInfo or {}
    return {
        active = services.SafeCall(api.GetActiveQuests) or {},
        available = services.SafeCall(api.GetAvailableQuests) or {},
        options = services.SafeCall(api.GetOptions) or {},
    }
end

-- The menu as JustQuest judged it: each option with its classification, each quest with why
-- it was skipped.
local function DescribeMenu(menu)
    local out = {}
    local gossipEngine, questEngine, services = GetGossipEngine(), GetQuestEngine(), GetServices()
    for _, option in ipairs(menu.options) do
        local judged = gossipEngine and services.SafeCall(gossipEngine.ExplainOption, option) or "?"
        out[#out + 1] = string.format('option %s "%s" icon=%s flags=%s auto=%s: %s',
            Plain(option.gossipOptionID or option.orderIndex), Plain(option.name), Plain(option.icon),
            Plain(option.flags), Plain(option.selectOptionWhenOnlyOption), Plain(judged))
    end
    local why = {}
    if questEngine then
        local ok, _, _, _, skipped = pcall(questEngine.GetActionableQuests, menu.active, menu.available, false, true)
        for _, quest in ipairs(ok and skipped or {}) do
            if not IsSecret(quest.title) then why[quest.title or "?"] = quest.reason end
        end
    end
    for _, kind in ipairs({ "active", "available" }) do
        for _, quest in ipairs(menu[kind]) do
            local title = Plain(quest.title)
            out[#out + 1] = string.format('%s quest %s "%s": %s', kind, Plain(quest.questID), title,
                Plain(why[title] or "would act"))
        end
    end
    return out
end

local function MenuHasContent(menu)
    return menu and (#menu.options + #menu.active + #menu.available) > 0
end

-- Judged now, not when the conversation ends: by then the quest is in the log and the menu
-- would read as rightly skipped.
local function AddDetail(key, menu)
    local lines = {}
    if menu then
        describing = true
        local ok, result = pcall(DescribeMenu, menu)
        describing = false
        lines = ok and result or { "could not be described: " .. Plain(result) }
    end
    talk.details[#talk.details + 1] = { key = key, lines = lines }
end

local function OpenTalk()
    if talk then return talk end
    local services = GetServices()
    Count("talks")
    talk = {
        n = session.counts.talks, at = Clock(), steps = {}, flags = {}, details = {},
        guid = services.SafeCall(UnitGUID, "npc"),   -- may be secret: only SameNPC compares it
        npc = Plain(services.SafeCall(UnitName, "npc") or "?"),
        zone = Plain(GetRealZoneText and GetRealZoneText() or "?"),
    }
    return talk
end

local function Flag(name)
    if not talk.flags[name] then
        talk.flags[name] = true
        talk.flags[#talk.flags + 1] = name
        Count(name)
    end
end

local function SaveLines(since, limit)
    local first = #recent
    while first > 1 and recent[first - 1].t >= since and #recent - first + 2 <= limit do first = first - 1 end
    for i = math.max(first, 1), #recent do
        if recent[i].t >= since and not recent[i].saved then
            recent[i].saved = true
            Row("LOG", string.format("@%.2f %s", recent[i].t, recent[i].text))
        end
    end
end

-- The window ended without a step: worth a look only if it offered something.
local function LeaveWindow()
    local window = talk and talk.window
    if not window or window.stepped then return end
    talk.window = nil
    if window.kind == "menu" and not MenuHasContent(window.menu) then return end
    talk.steps[#talk.steps + 1] = string.format("left %s after %.2fs (%s)", window.name,
        Clock() - window.at, window.why or "no decision")
    AddDetail("left|" .. window.name .. "|" .. (window.why or ""), window.menu)
    Flag("left")
end

-- A hand-in on its way: { quest, step, closed, said }. QUEST_TURNED_IN ends it; if the window closes
-- (closed) and that never comes, it was refused.
local handIn = nil

local function SettleHandIn()
    local sent = handIn
    handIn = nil
    if not (sent and sent.closed and talk and talk.steps[sent.step]) then return end
    talk.steps[sent.step] = talk.steps[sent.step] .. " => refused"
        .. (sent.said and ': "' .. sent.said .. '"' or "")
    Flag("refused")
end

local function CloseTalk()
    if not talk then return end
    SettleHandIn()
    LeaveWindow()
    local now = Clock()
    local flags = #talk.flags > 0 and table.concat(talk.flags, ",") or "ok"
    -- A window that opened and closed on its own, with nothing in it, is no conversation.
    if #talk.steps > 0 or #talk.flags > 0 then
        Row("TALK", string.format('#%d [%s] "%s" %s, %.1fs: %s', talk.n, flags, talk.npc, talk.zone,
            now - talk.at, table.concat(talk.steps, " > ")))
        local fresh = false
        for _, detail in ipairs(talk.details) do
            local lines = detail.lines
            local key = talk.npc .. "|" .. detail.key .. "|" .. table.concat(lines, "|")
            if seenDetail[key] then
                Row("SAME", string.format("#%d as #%d", talk.n, seenDetail[key]))
            else
                Remember(key, talk.n)
                fresh = true
                for _, line in ipairs(lines) do Row("MENU", string.format("#%d %s", talk.n, line)) end
            end
        end
        if fresh then SaveLines(talk.at - 0.05, LIMITS.DETAIL_LINES) end
    end
    talk, lastAction = nil, nil
end

local function OpenWindow(kind, name, menu)
    OpenTalk()
    local window = talk.window
    -- The client repeats GOSSIP_SHOW for one menu; its wait runs from the first. And an engine can
    -- answer a quest window before its event reaches this recorder (see CurrentQuest).
    if window and window.name == name and (not window.stepped or window.at == Clock()) then
        window.menu = menu or window.menu
        return
    end
    LeaveWindow()
    if lastAction and not lastAction.reply then
        lastAction.reply = Clock() - lastAction.at
        talk.steps[#talk.steps] = talk.steps[#talk.steps] .. string.format(" (next window %.2fs)", lastAction.reply)
    end
    talk.window = { kind = kind, name = name, at = Clock(), menu = menu }
    -- An engine that judged this window on the event itself has already said why.
    if lastWhy and lastWhy.at == talk.window.at then talk.window.why = lastWhy.why end
end

-- Another quest giver's window is another conversation, however soon it opens.
local function EndOtherTalk()
    local gossipEngine = GetGossipEngine()
    local npc = GetServices().SafeCall(UnitGUID, "npc")
    if talk and talk.guid and npc and gossipEngine and gossipEngine.SameNPC
       and not gossipEngine.SameNPC(npc, talk.guid) then
        CloseTalk()
    end
end

local function OpenMenu()
    EndOtherTalk()
    OpenWindow("menu", "menu", Lists())
end

-- Something the game did or said right after a step, joined to that step's text.
local function NoteOutcome(text)
    if not (talk and #talk.steps > 0) then return end
    talk.steps[#talk.steps] = talk.steps[#talk.steps] .. " => " .. text
end

-- ============================================================
-- Steps: who took them
-- ============================================================

-- "JustQuest", "game" (the client's own auto-pick), "you", or another addon's folder name.
local function Actor()
    local stack = debugstack and debugstack(2, 25, 0) or ""
    if IsSecret(stack) then return "?" end
    local other
    for line in stack:gmatch("[^\n]+") do
        local folder, file = line:match("AddOns[/\\]([^/\\]+)[/\\]([^:\"%]]*)")
        if folder == ADDON_NAME then
            if not file:find("Capture.lua", 1, true) then return "JustQuest" end
        elseif folder and not folder:find("^Blizzard_") then
            other = other or folder
        end
    end
    if other then return other end
    return stack:find("HandleShow", 1, true) and "game" or "you"
end

local function Step(what, who)
    OpenTalk()
    local window = talk.window
    local waited = window and not window.stepped and (Clock() - window.at) or nil
    local text = string.format("%s %s%s", who, what, waited and string.format(" %.2fs", waited) or "")
    if who == "JustQuest" or who == "game" then
        Count(who == "game" and "game steps" or "auto steps")
        if who == "JustQuest" and waited and waited > SLOW_STEP then
            Flag("slow")
            -- No menu: what it picked is on its way by now and would read as skipped.
            AddDetail("slow|" .. window.name)
        end
    else
        local services = GetServices()
        local why = services.IsManualConversation and services.IsManualConversation() and "modifier held"
            or window and window.why or "before JustQuest decided"
        text = text .. " (" .. why .. ")"
        Count("hand steps")
        Flag("hand")
        AddDetail("hand|" .. what .. "|" .. why, window and window.menu)
    end
    talk.steps[#talk.steps + 1] = text
    if window then window.stepped = true end
    lastAction = { at = Clock(), who = who }
end

local function OptionText(key, value)
    local menu = talk and talk.window and talk.window.menu
    for _, option in ipairs(menu and menu.options or {}) do
        if option[key] == value then
            return string.format('option %s "%s"', Plain(option.gossipOptionID or option.orderIndex), Plain(option.name))
        end
    end
    return "option " .. Plain(value)
end

local function QuestText(verb, questID, title)
    return string.format('%s %s "%s"', verb, Plain(questID or "?"), Plain(title or "?"))
end

local function ListedQuest(verb, questID)
    local menu = talk and talk.window and talk.window.menu
    for _, kind in ipairs({ "active", "available" }) do
        for _, quest in ipairs(menu and menu[kind] or {}) do
            if quest.questID == questID then return QuestText(verb, questID, quest.title) end
        end
    end
    return QuestText(verb, questID)
end

-- With `window`, makes sure that quest window is the open one first: the engines hear the event
-- before this recorder does, and may already have answered it.
local function CurrentQuest(verb, window)
    local questID, title = GetQuestID and GetQuestID(), GetTitleText and GetTitleText()
    if window then OpenWindow(window, QuestText(window .. " window", questID, title)) end
    return QuestText(verb, questID, title)
end

-- ============================================================
-- Automation away from a dialog
-- ============================================================

-- Modules whose engine lines are events of their own. Waiting and polling lines are not.
local OTHER_MODULES = { Container = true, Delve = true, Instance = true, QuickExit = true, Movie = true }
local OTHER_NOISE = { "no choice info", "already answered", "no tiers on the picker yet", "opening unavailable" }
local OTHER_REPEAT = 60  -- seconds before the same status is worth a second row
local otherAt = {}       -- text -> when it was last a row
local choice             -- the power or quest choice on screen: { labels, why }

-- `quiet`: seconds the same text stays unrecorded. Without it every call is an event of its own.
local function Other(text, quiet)
    if quiet then
        local last = otherAt[text]
        if last and Clock() - last < quiet then return end
        otherAt[text] = Clock()
    end
    Count("other")
    Row("OTHER", text)
end

local function NoteOtherLine(module, message, text)
    if module == "Quest" then
        -- Judged again on every quest log update while the tracker button stays up.
        if message:find("^Popup ") then
            Other(text, message:find("SKIP", 1, true) and math.huge or nil)
        end
        return
    end
    if not OTHER_MODULES[module] then return end
    for _, noise in ipairs(OTHER_NOISE) do
        if message:find(noise, 1, true) then return end
    end
    if module == "Delve" and choice then choice.why = Plain(message) end
    Other(text, module == "Delve" and OTHER_REPEAT or nil)
end

local function InstallOtherHooks(hook)
    -- Only boxes: the player uses other bag items all the time.
    hook(C_Container, "UseContainerItem", function(bag, slot)
        local ok, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
        if not (ok and info and info.hasLoot) then return end
        local who = Actor()
        if who ~= "JustQuest" then Other(string.format("%s opened container %s", who, Plain(info.itemID))) end
    end)
    hook(C_PlayerChoice, "SendPlayerChoiceResponse", function(button)
        local who = Actor()
        Other(string.format("%s picked choice %s%s", who, Plain(choice and choice.labels[button] or button),
            who ~= "JustQuest" and " (" .. (choice and choice.why or "no decision") .. ")" or ""))
    end)
    for name, verb in pairs({ ShowQuestOffer = "offer", ShowQuestComplete = "hand-in" }) do
        hook(nil, name, function(questID)
            Other(string.format("%s opened tracker %s %s", Actor(), verb, Plain(questID)))
        end)
    end
    hook(nil, "ConfirmAcceptQuest", function() Other(Actor() .. " joined a group member's quest") end)
end

-- Post-hooks can't be removed, so they are placed once, by the first capture, and check `session`.
local function InstallHooks()
    if hooked or not hooksecurefunc then return end
    hooked = true
    local function hook(owner, name, describe)
        local target = owner or _G
        -- `owner` is nil for a global, and for an API table this client does not have.
        if type(target[name]) ~= "function" then return end
        local function after(...)
            if not session then return end
            Booked(name, function(...)
                -- Before anything is described: an engine can answer a quest window before its
                -- event reaches this recorder, and describing the step opens that window here.
                EndOtherTalk()
                local what = describe(...)
                if what then Step(what, Actor()) end
            end, ...)
        end
        if owner then hooksecurefunc(owner, name, after) else hooksecurefunc(name, after) end
    end
    InstallOtherHooks(hook)
    if C_GossipInfo then
        hook(C_GossipInfo, "SelectOption", function(id) return OptionText("gossipOptionID", id) end)
        hook(C_GossipInfo, "SelectOptionByIndex", function(index)
            -- The client takes a lone option before this recorder hears that the menu opened.
            if Actor() == "game" then OpenMenu() end
            return OptionText("orderIndex", index)
        end)
        hook(C_GossipInfo, "SelectActiveQuest", function(id) return ListedQuest("open", id) end)
        hook(C_GossipInfo, "SelectAvailableQuest", function(id) return ListedQuest("open", id) end)
    end
    hook(nil, "SelectActiveQuest", function(i)
        return QuestText("open", GetActiveQuestID and GetActiveQuestID(i), (GetActiveTitle(i)))
    end)
    hook(nil, "SelectAvailableQuest", function(i)
        return QuestText("open", (select(5, GetAvailableQuestInfo(i))), (GetAvailableTitle(i)))
    end)
    hook(nil, "AcceptQuest", function() return CurrentQuest("accept", "offer") end)
    hook(nil, "AcknowledgeAutoAcceptQuest", function() return CurrentQuest("acknowledge", "offer") end)
    -- A step only when JustQuest closes an offer the server had already accepted; it also closes
    -- one that stays up after an accept, which is already a step.
    hook(nil, "CloseQuest", function()
        if Actor() ~= "JustQuest" then return nil end
        local window = talk and talk.window
        if window and window.stepped and window.name == CurrentQuest("offer window") then return nil end
        return CurrentQuest("close auto-accepted", "offer")
    end)
    hook(nil, "DeclineQuest", function() return CurrentQuest("decline", "offer") end)
    hook(nil, "CompleteQuest", function() return CurrentQuest("complete", "progress") end)
    hook(nil, "GetQuestReward", function(choice)
        SettleHandIn()
        local count = GetNumQuestChoices and GetNumQuestChoices() or 0
        local text = CurrentQuest("hand in", "reward")
        handIn = { quest = Plain(GetQuestID and GetQuestID() or 0), step = (talk and #talk.steps or 0) + 1 }
        if count > 1 then return text .. " reward " .. Plain(choice) end
        -- What the client knew: a page can open with its choices missing.
        local questID = GetQuestID and GetQuestID() or 0
        local call = GetServices().SafeCall
        local loaded = HaveQuestRewardData and call(HaveQuestRewardData, questID)
        return string.format("%s (choices %d, log %s, data %s)", text, count,
            Plain(GetNumQuestLogChoices and call(GetNumQuestLogChoices, questID, true) or "?"),
            loaded and "loaded" or "missing")
    end)
end

-- ============================================================
-- Events and engine lines
-- ============================================================

-- One row per distinct error in a capture. Returns whether this one was new.
local function RecordError(text)
    if seenDetail["error|" .. text] then return false end
    Remember("error|" .. text, true)
    Count("errors")
    Row("ERROR", text)
    return true
end

-- Fed by Services.Debug. Also remembers why the open window was left alone, which is what a
-- step by hand needs explained.
local function EngineLine(module, message)
    local text = Plain(module) .. ": " .. Plain(message)
    if #text > 400 then text = text:sub(1, 397) .. "..." end
    recent[#recent + 1] = { t = Clock(), text = text }
    if #recent > LIMITS.RECENT then table.remove(recent, 1) end

    if module == "SafeCall" or module == "Timer" then
        if talk then Flag("error") end
        RecordError(text)
        return
    end
    if text:find("Quest: Follow-up cue", 1, true) then NoteOutcome("hint shown") end
    NoteOtherLine(module, tostring(message), text)

    local why = module == "State" and text:match("%-> IDLE %((.-)%)")
        or text:match("^Services: DispatchContent skipped: (.*)")
        or text:match("^Rewards: HALT: (.*)")
        or text:match("^Quest: QUEST_DETAIL (blocked by %w+)")
    if not why then return end
    lastWhy = { at = Clock(), why = why }
    local window = talk and talk.window
    if window then window.why = why end
end
function Capture.OnEngineLine(module, message)
    if session and not describing then Booked("line", EngineLine, module, message) end
end

local function QuestWindow(kind)
    EndOtherTalk()
    OpenWindow(kind, CurrentQuest(kind .. " window"))
end

local function CloseTalkWhenIdle()
    local current = talk
    if not (current and C_Timer) then return end
    current.closing = (current.closing or 0) + 1
    local turn = current.closing
    C_Timer.After(TALK_GAP, function()
        if not session or talk ~= current or current.closing ~= turn then return end
        if not GetServices().IsInteractionFrameOpen() then Booked("end", CloseTalk) end
    end)
end

local function InteractionName(value)
    return IsSecret(value) and Plain(value) or GetServices().InteractionName(value)
end

local handlers = {}

handlers.GOSSIP_SHOW = OpenMenu
function handlers.GOSSIP_OPTIONS_REFRESHED()
    if talk and talk.window and talk.window.menu then talk.window.menu = Lists() end
end
function handlers.QUEST_GREETING()
    EndOtherTalk()
    OpenWindow("greeting", "quest list")
end
function handlers.QUEST_DETAIL() QuestWindow("offer") end
function handlers.QUEST_PROGRESS() QuestWindow("progress") end
function handlers.QUEST_COMPLETE()
    if handIn and handIn.closed then SettleHandIn() end  -- else it answers this very page
    QuestWindow("reward")
end
function handlers.GOSSIP_CLOSED(continuing)
    if not continuing and talk and talk.window and talk.window.kind == "menu" then LeaveWindow() end
    CloseTalkWhenIdle()
end
function handlers.QUEST_FINISHED()
    if handIn then handIn.closed = true end
    if talk and talk.window and talk.window.kind ~= "menu" then LeaveWindow() end
    CloseTalkWhenIdle()
end
function handlers.QUEST_ACCEPTED(questID)
    Count("accepted")
    NoteOutcome("accepted " .. Plain(questID))
end
function handlers.QUEST_TURNED_IN(questID)
    if handIn and handIn.quest == Plain(questID) then handIn = nil end
    Count("handed in")
    NoteOutcome("handed in " .. Plain(questID))
end
function handlers.PLAYER_INTERACTION_MANAGER_FRAME_SHOW(kind)
    local T = Enum and Enum.PlayerInteractionType or {}
    if kind == T.Gossip or kind == T.QuestGiver then return end
    NoteOutcome("opened " .. InteractionName(kind))
end
function handlers.PLAYER_CHOICE_UPDATE()
    local info = GetServices().SafeCall(C_PlayerChoice and C_PlayerChoice.GetCurrentPlayerChoiceInfo)
    if not (info and info.options) then return end
    local labels, names = {}, {}
    for _, option in ipairs(info.options) do
        local name = Plain(option.header or "?")
        names[#names + 1] = name
        for _, button in ipairs(option.buttons or {}) do labels[button.id] = name end
    end
    local why = choice and choice.id == info.choiceID and choice.why or nil
    choice = { id = info.choiceID, labels = labels, why = why }
    Other("choice " .. Plain(info.choiceID) .. " offers " .. table.concat(names, " / "), OTHER_REPEAT)
end
function handlers.PLAYER_CHOICE_CLOSE() choice = nil end
-- What the game told the player just after a step ("You have joined the queue...").
local function OnMessage(_, message)
    if lastAction and Clock() - lastAction.at < 3 then NoteOutcome('"' .. Plain(message) .. '"') end
end
-- The game explains a refused hand-in in chat only. The last line before the window closes.
function handlers.CHAT_MSG_SYSTEM(message)
    if handIn and not (handIn.closed and handIn.said) then handIn.said = Plain(message) end
end
handlers.UI_INFO_MESSAGE = OnMessage
handlers.UI_ERROR_MESSAGE = OnMessage
local function OnBlocked(addon, call)
    if IsSecret(addon) or addon ~= ADDON_NAME then return end
    Count("errors")
    Row("ERROR", "blocked call " .. Plain(call))
end
handlers.ADDON_ACTION_BLOCKED = OnBlocked
handlers.ADDON_ACTION_FORBIDDEN = OnBlocked
-- Level and class are not known yet when a login switches the capture back on.
function handlers.PLAYER_ENTERING_WORLD()
    session.class, session.level = select(2, UnitClass("player")), UnitLevel("player")
end
function handlers.PLAYER_LOGOUT() Capture.Finish("reload or logout") end

-- Chained once: the client has no way to take a handler back out, so it checks `session`.
local errorHooked = false
local function InstallErrorHandler()
    if errorHooked or not (seterrorhandler and geterrorhandler) then return end
    errorHooked = true
    local previous = geterrorhandler()
    seterrorhandler(function(message, ...)
        if session and not IsSecret(message) and tostring(message):find(ADDON_NAME, 1, true) then
            local text = Plain(message)
            -- Core logs a failed handler just before it reports it here: already counted. Only the
            -- start is compared, because a long engine line is cut.
            local last = recent[#recent]
            if not (last and last.text:find(text:sub(1, 200), 1, true)) and RecordError(text) then
                SaveLines(Clock() - 5, LIMITS.DETAIL_LINES)
            end
        end
        if previous then return previous(message, ...) end
    end)
end

-- ============================================================
-- Control
-- ============================================================

-- Settings that differ from the defaults: a capture is unreadable without them.
local function ChangedSettings()
    local config, defaults, out = GetConfig(), JustQuest.Constants.DEFAULTS.profile, {}
    local function add(module, key, default)
        local value = config and config.Get(module, key)
        if type(default) == "table" then
            local entries = 0
            for _ in pairs(type(value) == "table" and value or {}) do entries = entries + 1 end
            if entries > 0 then out[#out + 1] = string.format("%s.%s=%d entries", module, key, entries) end
        elseif value ~= default then
            out[#out + 1] = string.format("%s%s=%s", module and module .. "." or "", key, tostring(value))
        end
    end
    for key, default in pairs(defaults) do
        if key == "quest" or key == "gossip" then
            for name, value in pairs(default) do add(key, name, value) end
        elseif type(default) ~= "table" then
            add(nil, key, default)
        end
    end
    table.sort(out)
    return table.concat(out, ", ")
end

local function Begin()
    local services = GetServices()
    local store = JustQuestCapture
    if type(store) ~= "table" or type(store.sessions) ~= "table" then
        store = { sessions = {} }
        JustQuestCapture = store
    end
    local version, build = GetBuildInfo()
    startedAt = GetTime()
    recent, seenDetail, seenCount, talk, lastAction = {}, {}, 0, nil, nil
    otherAt, choice, lastWhy = {}, nil, nil
    rowsUntilTrim = 0
    session = {
        id = date("%Y%m%d-%H%M%S"),
        client = (JustQuest.Constants.IS_FOREVER and "Forever " or "Retail ") .. tostring(version) .. "." .. tostring(build),
        addon = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ADDON_NAME, "Version") or "?",
        settings = ChangedSettings(),
        class = select(2, UnitClass("player")), level = UnitLevel("player"),
        rows = {}, counts = {}, dropped = 0, ms = 0, maxMs = 0,
    }
    store.sessions[#store.sessions + 1] = session

    InstallHooks()
    InstallErrorHandler()
    eventFrame = eventFrame or CreateFrame("Frame")
    for event in pairs(handlers) do JustQuest.Core.RegisterEvent(eventFrame, event) end
    eventFrame:SetScript("OnEvent", function(_, event, ...)
        if session then Booked(event, handlers[event], ...) end
    end)
    services.SetRecorder(Capture.OnEngineLine)
end

local function Summary(s)
    local c = s.counts
    return string.format("%d conversations; %d steps by JustQuest, %d by hand; %d slow, %d left open, %d other events, %d errors, %d marks; cost %.1f ms in total, %.2f ms at most",
        c.talks or 0, c["auto steps"] or 0, c["hand steps"] or 0, c.slow or 0, c.left or 0, c.other or 0, c.errors or 0, c.marks or 0,
        s.ms or 0, s.maxMs or 0)
end

-- Closes the running session's record. The toggle itself is left as it is.
function Capture.Finish(reason)
    if not session then return end
    Booked("end", CloseTalk)
    session.seconds = math.floor(Clock())
    session.stopped = reason
    local finished = session
    session = nil
    GetServices().SetRecorder(nil)
    if eventFrame then
        eventFrame:UnregisterAllEvents()
        eventFrame:SetScript("OnEvent", nil)
    end
    -- Logins and reloads without a single conversation would push out the ones that matter.
    local sessions = JustQuestCapture.sessions
    if #finished.rows == 0 and sessions[#sessions] == finished then sessions[#sessions] = nil end
    return finished
end

function Capture.SetEnabled(on)
    local services = GetServices()
    if on and not session then
        Begin()
        JustQuestCapture.on = true
        services.Info("Capture |cff00ff00ON|r. It stays on, also after /reload, until you type /jq capture off."
            .. " |cff00ff00/jq mark <note>|r flags something odd right after it happens.")
    elseif not on and session then
        local finished = Capture.Finish("switched off")
        JustQuestCapture.on = nil
        services.Info("Capture |cffff6666OFF|r: " .. Summary(finished) .. ". Type |cff00ff00/reload|r to save it to disk.")
    else
        services.Info("Capture is already " .. (on and "on." or "off."))
    end
end

function Capture.Mark(note)
    local services = GetServices()
    if not session then services.Info("Capture is off. /jq capture switches it on.") return end
    note = note and note:match("^%s*(.-)%s*$") or ""
    Count("marks")
    Row("MARK", string.format("%s%s", note ~= "" and Plain(note) or "(no note)", talk and " in #" .. talk.n or ""))
    if talk then
        Flag("mark")
        if talk.window and talk.window.menu then
            AddDetail("mark" .. session.counts.marks, talk.window.menu)
        end
        for _, step in ipairs(talk.steps) do Row("STEP", string.format("#%d %s", talk.n, step)) end
    end
    SaveLines(Clock() - LIMITS.MARK_SECONDS, LIMITS.MARK_LINES)
    services.Info("Marked.")
end

function Capture.Command(rest)
    local services = GetServices()
    local verb = rest and rest:lower():match("^%s*(%S+)") or ""
    if verb == "" then return Capture.SetEnabled(not session) end
    if verb == "on" or verb == "start" then return Capture.SetEnabled(true) end
    if verb == "off" or verb == "stop" then return Capture.SetEnabled(false) end
    if verb == "clear" then
        if session then services.Info("Switch the capture off before clearing.") return end
        JustQuestCapture = nil
        services.Info("Saved captures cleared.")
        return
    end
    if verb ~= "status" then
        services.Info("Usage: /jq capture [on||off||status||clear], /jq mark <note>")
        return
    end
    if session then
        services.Info(string.format("Capture on for %d min: %s.", math.floor(Clock() / 60), Summary(session)))
    else
        services.Info("Capture is off; " .. #(JustQuestCapture and JustQuestCapture.sessions or {}) .. " saved.")
    end
end

function Capture.Initialize()
    if JustQuestCapture and JustQuestCapture.on and not session then Begin() end
end

JustQuest.Core.RegisterModule("Capture", Capture)

return Capture
