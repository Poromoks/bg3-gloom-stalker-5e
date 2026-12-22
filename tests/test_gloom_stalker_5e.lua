-- Automated unit tests for Mod/Mods/GloomStalker5e/ScriptExtender/Lua/Server/GloomStalker5e.lua
-- Run with: lua5.4 tests/test_gloom_stalker_5e.lua

local listeners = {}
local consoleCommands = {}
local nowMs = 10000

local chars = {}

local function normId(id)
    if type(id) == "string" and #id >= 36 then
        return id:sub(-36):lower()
    end
    return id
end

local function newChar(id, opts)
    opts = opts or {}
    chars[normId(id)] = {
        fullId = id,
        wisdom = opts.wisdom or 10,
        race = opts.race or "0eb594cb-8820-4be6-a58d-8be7a1a98fba", -- Human
        passives = opts.passives or {},
        spells = opts.spells or {},
        statuses = opts.statuses or {},
        inCombat = opts.inCombat or false,
    }
end

local function getChar(id)
    return chars[normId(id)]
end

-- Real BG3SE representation: stat.SpellRoll is a table { Default = "..." }, NOT a plain string!
local spellStats = {
    Target_MainHandAttack = {
        UseCosts = "ActionPoint:1",
        SpellRoll = { Default = "Attack(AttackType.MeleeWeaponAttack)" },
    },
    Projectile_MainHandAttack = {
        UseCosts = "ActionPoint:1",
        SpellRoll = { Default = "Attack(AttackType.RangedWeaponAttack)" },
    },
    Target_OffHandAttack = {
        UseCosts = "BonusActionPoint:1",
        SpellRoll = { Default = "Attack(AttackType.MeleeOffHandWeaponAttack)" },
    },
    Target_DreadAmbusher = {
        UseCosts = "",
        SpellRoll = { Default = "Attack(AttackType.MeleeWeaponAttack)" },
    },
    Projectile_DreadAmbusher = {
        UseCosts = "",
        SpellRoll = { Default = "Attack(AttackType.RangedWeaponAttack)" },
    },
    Shout_ActionSurge = {
        UseCosts = "",
        SpellRoll = {},
    },
    Throw_Throw = {
        UseCosts = "ActionPoint:1",
        SpellRoll = {},
    },
    Target_Shove = {
        UseCosts = "ActionPoint:1",
        SpellRoll = {},
    },
}

Ext = {
    Utils = {
        Print = function() end,
        PrintWarning = function(m) error("Unexpected warning: " .. tostring(m)) end,
        MonotonicTime = function() return nowMs end,
    },
    Entity = {
        Get = function(id)
            local c = getChar(id)
            if not c then return nil end
            local wisMod = math.floor((c.wisdom - 10) / 2)
            return {
                Race = { Race = c.race },
                Stats = {
                    Abilities = { 0, 10, 16, 14, 10, c.wisdom, 10 },
                    AbilityModifiers = { 0, 0, 3, 2, 0, wisMod, 0 },
                },
            }
        end,
    },
    Stats = {
        Get = function(name) return spellStats[name] end,
    },
    Osiris = {
        RegisterListener = function(event, arity, when, fn)
            listeners[event] = listeners[event] or {}
            table.insert(listeners[event], { arity = arity, when = when, fn = fn })
        end,
    },
    RegisterConsoleCommand = function(name, fn)
        consoleCommands[name] = fn
    end,
}

Osi = {
    DB_Players = {
        Get = function()
            local rows = {}
            for _, c in pairs(chars) do
                table.insert(rows, { c.fullId })
            end
            return rows
        end,
    },
    HasPassive = function(id, p) local c = getChar(id); return (c and c.passives[p]) and 1 or 0 end,
    AddPassive = function(id, p) getChar(id).passives[p] = true end,
    RemovePassive = function(id, p) getChar(id).passives[p] = nil end,
    HasSpell = function(id, s) local c = getChar(id); return (c and c.spells[s]) and 1 or 0 end,
    RemoveSpell = function(id, s) getChar(id).spells[s] = nil end,
    HasActiveStatus = function(id, st) local c = getChar(id); return (c and c.statuses[st]) and 1 or 0 end,
    ApplyStatus = function(id, st) getChar(id).statuses[st] = true end,
    RemoveStatus = function(id, st) getChar(id).statuses[st] = nil end,
    IsInCombat = function(id) local c = getChar(id); return (c and c.inCombat) and 1 or 0 end,
    GetAbility = function(id) return getChar(id).wisdom end,
}

local function fire(event, ...)
    for _, entry in ipairs(listeners[event] or {}) do
        entry.fn(...)
    end
end

-- Load the actual server module
dofile("Mod/Mods/GloomStalker5e/ScriptExtender/Lua/Server/GloomStalker5e.lua")

local HUMAN_UUID = "11111111-2222-3333-4444-555555555555"
local HUMAN_FULL = "S_Player_Tav_" .. HUMAN_UUID

-- Test 1: Dynamic Wisdom Initiative & respec cleanup
newChar(HUMAN_FULL, { wisdom = 8, passives = { DreadAmbusher = true, UmbralSight = true, UmbralSight_Invisibility = true } })
fire("LevelGameplayStarted", "ACT1", 0)
assert(not getChar(HUMAN_FULL).statuses.DREAD_AMBUSHER_INIT_1, "WIS 8 (-1) should grant +0 Initiative")

getChar(HUMAN_FULL).wisdom = 16
fire("LeveledUp", HUMAN_FULL)
assert(getChar(HUMAN_FULL).statuses.DREAD_AMBUSHER_INIT_3, "WIS 16 (+3) should apply DREAD_AMBUSHER_INIT_3")

getChar(HUMAN_FULL).wisdom = 18
fire("Equipped", "ITEM_KHALID", HUMAN_FULL)
assert(getChar(HUMAN_FULL).statuses.DREAD_AMBUSHER_INIT_4, "WIS 18 (+4) should apply DREAD_AMBUSHER_INIT_4")
assert(not getChar(HUMAN_FULL).statuses.DREAD_AMBUSHER_INIT_3, "Old INIT_3 should be removed")

-- Test 2: Umbral Sight Darkvision stacking + legacy save migration
assert(getChar(HUMAN_FULL).statuses.UMBRAL_SIGHT_DV_18, "Human should get 18m Darkvision")

local ELF_FULL = "S_Player_Elf_aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
local DROW_FULL = "S_Player_Drow_99999999-8888-7777-6666-555555555555"
newChar(ELF_FULL, {
    wisdom = 14,
    passives = { DreadAmbusher = true, Darkvision = true, SuperiorDarkvision = true },
    spells = { Shout_UmbralCloak = true, Shout_Hide_DreadAmbusher = true, Shout_DisguiseSelf = true },
})
newChar(DROW_FULL, {
    wisdom = 16,
    race = "c5f8ebdd-f4a5-4d2d-9eab-4a8d1b1dd724", -- Lolth-Sworn Drow
    passives = { DreadAmbusher = true, SuperiorDarkvision = true },
    spells = { Shout_UmbralCloak = true, Shout_DisguiseSelf = true },
})
fire("LevelGameplayStarted", "ACT1", 0)

assert(getChar(ELF_FULL).passives.UmbralSight, "Legacy Elf should receive UmbralSight")
assert(not getChar(ELF_FULL).passives.SuperiorDarkvision, "Legacy Elf should lose non-racial SuperiorDarkvision")
assert(not getChar(ELF_FULL).spells.Shout_UmbralCloak, "Legacy Elf should lose Shout_UmbralCloak")
assert(not getChar(ELF_FULL).spells.Shout_Hide_DreadAmbusher, "Legacy Elf should lose Shout_Hide_DreadAmbusher")
assert(getChar(ELF_FULL).spells.Shout_DisguiseSelf, "Legacy Elf should keep Shout_DisguiseSelf")
assert(getChar(ELF_FULL).statuses.UMBRAL_SIGHT_DV_21, "Elf (12m racial) should get 21m (+9m) Darkvision")

assert(getChar(DROW_FULL).passives.SuperiorDarkvision, "Drow MUST keep racial SuperiorDarkvision")
assert(getChar(DROW_FULL).statuses.UMBRAL_SIGHT_DV_33, "Drow (24m racial) should get 33m (+9m) Darkvision")

-- Test 3: Dread Ambusher Turn 1 with BG3SE table SpellRoll + mixed Name_UUID / bare UUID + Action Surge
getChar(HUMAN_FULL).inCombat = true
fire("EnteredCombat", HUMAN_FULL, "COMBAT_1")
fire("TurnStarted", HUMAN_UUID) -- intentionally bare UUID to verify GUID normalization!
assert(getChar(HUMAN_FULL).statuses.DREAD_AMBUSHER, "Turn 1 should grant DREAD_AMBUSHER (+3m speed)")
assert(not getChar(HUMAN_FULL).statuses.DREAD_AMBUSHER_UNLOCKED, "Should not unlock before Attack action")

-- Bonus action off-hand attack must NOT unlock Dread Ambusher
fire("UsingSpell", HUMAN_FULL, "Target_OffHandAttack", "Target", "None", 1)
assert(not getChar(HUMAN_FULL).statuses.DREAD_AMBUSHER_UNLOCKED, "Off-hand bonus attack must not unlock Dread Ambusher")

-- Main hand Attack action (with BG3SE table SpellRoll.Default) MUST unlock Dread Ambusher
fire("UsingSpell", HUMAN_FULL, "Target_MainHandAttack", "Target", "None", 2)
assert(getChar(HUMAN_FULL).statuses.DREAD_AMBUSHER_UNLOCKED, "Attack action with table SpellRoll.Default must unlock Dread Ambusher")

-- Action Surge BEFORE spending Extra Attack
fire("CastedSpell", HUMAN_UUID, "Shout_ActionSurge", "Shout", "None", 3)

-- Extra Attack (with EXTRA_ATTACK status active) must NOT consume the 2nd Action Surge unlock prematurely
getChar(HUMAN_FULL).statuses.EXTRA_ATTACK = true
fire("UsingSpell", HUMAN_FULL, "Target_MainHandAttack", "Target", "None", 4)
getChar(HUMAN_FULL).statuses.EXTRA_ATTACK = nil

-- Use 1st Dread Ambusher attack -> removes UNLOCKED, KEEPS +3m speed!
fire("CastedSpell", HUMAN_FULL, "Target_DreadAmbusher", "Target", "None", 5)
assert(not getChar(HUMAN_FULL).statuses.DREAD_AMBUSHER_UNLOCKED, "1st Dread Ambusher spent before 2nd Attack action")
assert(getChar(HUMAN_FULL).statuses.DREAD_AMBUSHER, "+3m movement MUST remain after Dread Ambusher attack")

-- Now take 2nd Attack action (from Action Surge) -> unlocks 2nd Dread Ambusher!
fire("UsingSpell", HUMAN_FULL, "Projectile_MainHandAttack", "Projectile", "None", 6)
assert(getChar(HUMAN_FULL).statuses.DREAD_AMBUSHER_UNLOCKED, "Action Surge Attack action should unlock 2nd Dread Ambusher")

-- Use 2nd Dread Ambusher -> removes UNLOCKED, still keeps +3m speed until TurnEnded
fire("CastedSpell", HUMAN_FULL, "Projectile_DreadAmbusher", "Projectile", "None", 7)
assert(not getChar(HUMAN_FULL).statuses.DREAD_AMBUSHER_UNLOCKED, "2nd Dread Ambusher spent")
assert(getChar(HUMAN_FULL).statuses.DREAD_AMBUSHER, "+3m movement still active until end of turn")

-- Turn 1 ends -> cleans up DREAD_AMBUSHER
fire("TurnEnded", HUMAN_FULL)
assert(not getChar(HUMAN_FULL).statuses.DREAD_AMBUSHER, "TurnEnded should remove DREAD_AMBUSHER")

-- Turn 2 -> no Dread Ambusher
fire("TurnStarted", HUMAN_FULL)
fire("UsingSpell", HUMAN_FULL, "Target_MainHandAttack", "Target", "None", 8)
assert(not getChar(HUMAN_FULL).statuses.DREAD_AMBUSHER, "Turn 2 should not apply DREAD_AMBUSHER")
assert(not getChar(HUMAN_FULL).statuses.DREAD_AMBUSHER_UNLOCKED, "Turn 2 should not unlock Dread Ambusher")
fire("LeftCombat", HUMAN_FULL, "COMBAT_1")
getChar(HUMAN_FULL).inCombat = false

-- Test 4: Initiating combat from stealth with an Attack action
nowMs = 20000
fire("UsingSpell", HUMAN_FULL, "Projectile_MainHandAttack", "Projectile", "None", 9)
nowMs = 20500
getChar(HUMAN_FULL).inCombat = true
fire("EnteredCombat", HUMAN_FULL, "COMBAT_2")
fire("TurnStarted", HUMAN_FULL)
assert(getChar(HUMAN_FULL).statuses.DREAD_AMBUSHER, "Ambush Turn 1 should grant +3m movement")
assert(getChar(HUMAN_FULL).statuses.DREAD_AMBUSHER_UNLOCKED, "Ambush attack initiating combat should immediately unlock Dread Ambusher")
fire("LeftCombat", HUMAN_FULL, "COMBAT_2")
getChar(HUMAN_FULL).inCombat = false

-- Test 5: Mid-Turn-1 save/reload recovery + Throw_Throw Attack action
local RELOAD_FULL = "S_Player_Reload_12345678-1234-1234-1234-1234567890ab"
newChar(RELOAD_FULL, {
    wisdom = 16,
    inCombat = true,
    passives = { DreadAmbusher = true, UmbralSight = true },
    statuses = { DREAD_AMBUSHER = true }, -- simulates loaded save mid-Turn-1 with empty combatState
})
fire("UsingSpell", RELOAD_FULL, "Throw_Throw", "Throw", "None", 10)
assert(getChar(RELOAD_FULL).statuses.DREAD_AMBUSHER_UNLOCKED, "Mid-Turn-1 reload recovery + Throw_Throw should unlock Dread Ambusher")

-- Test 6: Umbral Sight reveal expiry re-check respects toggle
getChar(HUMAN_FULL).statuses.UMBRAL_SIGHT_TOGGLED_ON = true
fire("StatusRemoved", HUMAN_FULL, "FAERIE_FIRE", "ENEMY", 11)
assert(getChar(HUMAN_FULL).statuses.UMBRAL_SIGHT_RECHECK, "Expiring Faerie Fire with toggle ON should trigger UMBRAL_SIGHT_RECHECK")
getChar(HUMAN_FULL).statuses.UMBRAL_SIGHT_RECHECK = nil
getChar(HUMAN_FULL).statuses.UMBRAL_SIGHT_TOGGLED_ON = nil
fire("StatusRemoved", HUMAN_FULL, "FAERIE_FIRE", "ENEMY", 12)
assert(not getChar(HUMAN_FULL).statuses.UMBRAL_SIGHT_RECHECK, "Expiring Faerie Fire with toggle OFF must not trigger re-check")

-- Test 7: Console commands execute cleanly
consoleCommands.gs5e("gs5e", "debug")
consoleCommands.gs5e("gs5e", "status")
consoleCommands.gs5e("gs5e", "sync")
consoleCommands.gs5e("gs5e", "debug")

print("ALL 7 LUA TEST SUITES PASSED!")
