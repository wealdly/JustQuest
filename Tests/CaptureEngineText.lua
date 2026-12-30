-- Run in Lua 5.1: loadfile(thisFile)(justQuestRoot).
-- Services/Capture.lua recognizes some engine debug lines by their text. Rewording one there
-- would quietly drop the reasons from recordings, so each text must still be in its source file.
local root = ...
assert(root, "Pass the JustQuest addon root")

local function Read(path)
    local file = assert(io.open(root .. "/" .. path, "rb"))
    local text = file:read("*a")
    file:close()
    return text
end

local capture = Read("Services/Capture.lua")
local TEXTS = {
    { "no choice info", "Engines/DelveEngine.lua" },
    { "already answered", "Engines/DelveEngine.lua" },
    { "no tiers on the picker yet", "Engines/DelveEngine.lua" },
    { "opening unavailable", "Engines/ContainerEngine.lua" },
    { "DispatchContent skipped: ", "Services/Services.lua" },
    { "HALT: ", "Engines/RewardEngine.lua" },
    { "QUEST_DETAIL blocked by ", "Engines/QuestEngine.lua", "QUEST_DETAIL (blocked by " },
    { "Follow-up cue", "Engines/QuestEngine.lua" },
    { "Popup ", "Engines/QuestEngine.lua" },
    { '"%s -> %s (%s)"', "Engines/SafetyEngine.lua", "-> IDLE" },
}
local listed = {}
for _, entry in ipairs(TEXTS) do
    local text, path, inCapture = entry[1], entry[2], entry[3] or entry[1]
    listed[text] = true
    assert(capture:find(inCapture, 1, true), "Capture.lua no longer reads '" .. inCapture .. "'")
    assert(Read(path):find(text, 1, true), path .. " no longer logs '" .. text .. "', which Capture.lua reads")
end
-- A text added to the noise list needs a row above.
local noise = assert(capture:match("local OTHER_NOISE = (%b{})"), "OTHER_NOISE in Capture.lua")
for text in noise:gmatch('"([^"]+)"') do
    assert(listed[text], "add '" .. text .. "' to TEXTS")
end

print("PASS: engine lines the capture reads still exist")
