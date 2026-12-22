-- Run in Lua 5.1: loadfile(thisFile)(justQuestRoot).
local root = ...
assert(root, "Pass the JustQuest addon root")

local function Context()
    local c = { items = {}, pets = {} }
    local e = setmetatable({}, { __index = _G })
    c.env = e
    local modules, ns = {}, { Core = {}, Constants = { IS_FOREVER = false } }
    e._G = e
    e.UnitLevel = function() return 80 end
    e.C_Item = {
        GetItemInfo = function(link) return "Test", link, 1, 1, 0 end,
        IsEquippableItem = function(link) return c.items[link].equippable == true end,
        IsUsableItem = function(link) return c.items[link].usable == true, false end,
    }
    e.C_TooltipInfo = { GetHyperlink = function(link)
        local item = c.items[link]
        local color = item.red and { r = 1, g = 0.125, b = 0.125 } or { r = 1, g = 1, b = 1 }
        return { lines = { { leftText = "Test", leftColor = color } } }
    end }
    -- Name first, speciesID thirteenth, as the client returns them.
    e.C_PetJournal = {
        GetPetInfoByItemID = function(itemID)
            local pet = c.pets[itemID]
            if not pet then return nil end
            return "Pet Name", "icon", 1, 2, "", "", false, false, true, true, true, 3, pet.species
        end,
        GetNumCollectedInfo = function(speciesID)
            assert(type(speciesID) == "number", "speciesID must be a number")
            return c.owned[speciesID] or 0, 3
        end,
    }
    c.owned = {}
    ns.Core.GetModule = function(name) return modules[name] end
    ns.Core.RegisterModule = function(name, mod) modules[name] = mod end
    modules.Services = {
        SafeCall = function(fn, ...)
            if not fn then return nil end
            local ok, result = pcall(fn, ...)
            if ok then return result end
            return nil
        end,
        Debug = function() end,
    }
    local chunk = assert(loadfile(root .. "\\Services\\GameData.lua"))
    setfenv(chunk, e)
    c.gd = chunk("JustQuest", ns)
    return c
end

local passed = 0
local function Check(name, ok)
    if not ok then error("FAIL " .. name) end
    print("PASS " .. name)
    passed = passed + 1
end

do
    local c = Context()
    c.items.gear = { equippable = true, usable = false }
    c.items.wrongArmor = { equippable = true, usable = false, red = true }
    c.items.potion = { equippable = false, usable = true }
    c.items.junk = { equippable = false, usable = false }
    Check("plain gear without an on-use effect counts as usable", c.gd.CanPlayerUseItem("gear") == true)
    Check("gear failing a requirement stays unusable", c.gd.CanPlayerUseItem("wrongArmor") == false)
    Check("non-gear still asks IsUsableItem", c.gd.CanPlayerUseItem("potion") == true)
    Check("non-gear without a use stays unusable", c.gd.CanPlayerUseItem("junk") == false)
end

do
    local c = Context()
    c.pets[100] = { species = 42 }
    local pet = { isCollectible = true, isPet = true, itemID = 100 }
    Check("unowned pet reads as not known", c.gd.IsCollectibleKnown(pet) == false)
    c.owned[42] = 1
    Check("owned pet reads as known", c.gd.IsCollectibleKnown(pet) == true)
    c.owned = setmetatable({}, { __index = function() error("api failure") end })
    Check("a failing collected count is unknown, never 'new'", c.gd.IsCollectibleKnown(pet) ~= false)
    local noSpecies = { isCollectible = true, isPet = true, itemID = 200 }
    Check("a pet with no readable species is unknown, never 'new'", c.gd.IsCollectibleKnown(noSpecies) ~= false)
    local toy = { isCollectible = true, isToy = true, itemID = 300 }
    c.env.C_ToyBox = {}
    c.env.PlayerHasToy = function(id) return c.toys[id] == true end
    c.toys = {}
    Check("unowned toy reads as not known", c.gd.IsCollectibleKnown(toy) == false)
    c.toys[300] = true
    Check("owned toy reads as known", c.gd.IsCollectibleKnown(toy) == true)
    c.env.PlayerHasToy = nil
    Check("a toy that cannot be checked is unknown, never 'new'", c.gd.IsCollectibleKnown(toy) == nil)
    c.pets = setmetatable({}, { __index = function() error("api failure") end })
    Check("a failing species lookup is unknown, never 'new'", c.gd.IsCollectibleKnown(pet) ~= false)
end

print(passed .. " game data fix tests passed")
