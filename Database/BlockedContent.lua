-- BlockedContent.lua - quests never automated, and dialog options that act the moment they are taken

local ADDON_NAME, JustQuest = ...

JustQuest.Database = JustQuest.Database or {}

-- ============================================================
-- BLOCKED QUESTS
-- ============================================================
-- All queries go through Services.IsQuestBlocked() which checks this combined
-- with user-configured blocked quests from Config. Do not call this table directly.

JustQuest.Database.BLOCKED_QUESTS = {
    -- ========================================
    -- Legion - Artifact/Class Hall
    -- ========================================
    [43923] = "Artifact Quest - Requires Manual Selection",
    [43924] = "Artifact Quest - Requires Manual Selection",
    [43925] = "Artifact Quest - Requires Manual Selection",

    -- ========================================
    -- Dragonflight - Profession Quests
    -- ========================================
    [71162] = "Profession Quest - Special Mechanics",
    [71165] = "Profession Quest - Special Mechanics",
    [71138] = "Profession Quest - Special Mechanics",
    [71178] = "Profession Quest - Special Mechanics",

    -- ========================================
    -- Classic - Problematic Quests
    -- ========================================
    [25] = "Classic Quest - Known Issues",
    [309] = "Classic Quest - Known Issues",
    [434] = "Classic Quest - Known Issues",
    [435] = "Classic Quest - Known Issues",
    [590] = "Classic Quest - Known Issues",
    [648] = "Classic Quest - Known Issues",
    [836] = "Classic Quest - Known Issues",
    [1246] = "Classic Quest - Known Issues",
    [1249] = "Classic Quest - Known Issues",
    [1324] = "Classic Quest - Known Issues",
}

-- ============================================================
-- COMMITTING GOSSIP OPTIONS
-- ============================================================
-- Dialog options that act the moment they are taken, with no window or prompt to back out of.
-- Never picked automatically (GossipEngine); the whitelist still can. Keyed by gossipOptionID.
-- Source: wago.tools table GossipNPCOption, column GossipIndex, filtered on GossipNpcOption
-- (Forever 1.60.1.71542, Retail 12.1.7.71586; refresh from the live builds).

JustQuest.Database.COMMITTING_OPTIONS = {
    -- Forever: battlemasters (9)
    [95855] = true, [95856] = true, [95940] = true, [96557] = true, [96558] = true, [96559] = true,
    [96560] = true, [96608] = true, [96609] = true, [96696] = true, [96697] = true, [97494] = true,
    [97495] = true, [97591] = true, [97593] = true, [97644] = true, [97645] = true, [97703] = true,
    [97704] = true, [97705] = true, [97747] = true, [97748] = true, [97842] = true, [97843] = true,
    [98023] = true, [98061] = true, [98062] = true, [98284] = true, [98287] = true, [98288] = true,
    [98354] = true, [98491] = true, [98492] = true, [98493] = true, [98494] = true, [98635] = true,
    [98636] = true, [98731] = true, [139443] = true, [140439] = true, [140447] = true, [140448] = true,
    [140449] = true, [140450] = true, [140620] = true, [140623] = true,
    -- Forever: transmog opt in / opt out (68, 69)
    [141439] = true, [141440] = true, [141520] = true, [141521] = true,
    -- Retail: battlemasters (9)
    [29090] = true, [29476] = true, [30093] = true, [30273] = true, [30552] = true, [30553] = true,
    [30944] = true, [31099] = true, [31115] = true, [31116] = true, [31117] = true, [31118] = true,
    [31119] = true, [31196] = true, [31197] = true, [31209] = true, [31544] = true, [32258] = true,
    [32259] = true, [32350] = true, [32477] = true, [32591] = true, [32661] = true, [32865] = true,
    [33254] = true, [33289] = true, [33348] = true, [33438] = true, [33466] = true, [33467] = true,
    [33468] = true, [33469] = true, [33470] = true, [33505] = true, [33506] = true, [33509] = true,
    [33577] = true, [33578] = true, [33840] = true, [33870] = true, [33879] = true, [33978] = true,
    [34049] = true, [34051] = true, [34052] = true, [34053] = true, [34140] = true, [34339] = true,
    [34427] = true, [34505] = true, [34528] = true, [34532] = true, [34561] = true, [34627] = true,
    [34641] = true, [34654] = true, [34655] = true, [34726] = true, [34874] = true, [34974] = true,
    [34975] = true, [35244] = true, [35316] = true, [35376] = true, [35735] = true, [35865] = true,
    [36066] = true, [36145] = true, [36146] = true, [36147] = true, [36148] = true, [36302] = true,
    [36303] = true, [36380] = true, [36381] = true, [36880] = true, [36881] = true, [37617] = true,
    [37618] = true, [37973] = true, [38185] = true, [38520] = true, [38775] = true, [44938] = true,
    -- Retail: experience gain off / on (16, 17)
    [36744] = true, [37656] = true, [37657] = true,
    -- Retail: world PvP and scenario queues (19, 25)
    [37519] = true, [38004] = true, [38717] = true, [40854] = true, [42151] = true, [42821] = true,
    [46514] = true, [120639] = true, [141562] = true, [141563] = true,
}


