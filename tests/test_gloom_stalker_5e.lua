-- Automated unit tests for Mod/Mods/GloomStalker5e/ScriptExtender/Lua/Server/GloomStalker5e.lua
-- Run with: lua5.4 tests/test_gloom_stalker_5e.lua

local listeners = {}
local consoleCommands = {}
local nowMs = 10000

local chars = {}

local function newChar(id, opts)
    opts = opts or {}
    chars[id] = {
        wisdom = opts.wisdom or 10,
        race = opts.race or "0eb594cb-8820-4be6-a58d-8be7a1a98fba", -- Human
        passives = opts.passives or {},
        spells = opts.spells or {},
        statuses = opts.statuses or {},
        inCombat = opts.inCombat or false,
    }
end

local spellStats = {
    Target_MainHandAttack = { UseCosts = "ActionPoint:1", SpellRoll = "Attack(AttackType.MeleeWeaponAttack)" },
    Projectile_MainHandAttack = { UseCosts = "ActionPoint:1", SpellRoll = "Attack(AttackType.RangedWeaponAttack)" },
    Target_OffHandAttack = { UseCosts = "BonusActionPoint:1", SpellRoll = "Attack(AttackType.MeleeOffHandWeaponAttack)" },
    Target_DreadAmbusher = { UseCosts = "", SpellRoll = "Attack(AttackType.MeleeWeaponAttack)" },
    Projectile_DreadAmbusher = { UseCosts = "", SpellRoll = "Attack(AttackType.RangedWeaponAttack)" },
    Shout_ActionSurge = { UseCosts = "", SpellRoll = "" },
    Target_Shove = { UseCosts = "ActionPoint:1", SpellRoll = "" },
}

Ext = {
    Utils = {
        Print = function() end,
        PrintWarning = function(m) error("Unexpected warning: " .. tostring(m)) end,
        MonotonicTime = function() return nowMs end,
    },
    Entity = {
        Get = function(id)
            local c = chars[id]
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
            for id in pairs(chars) do
                table.insert(rows, { id })
            end
            return rows
        end,
    },
    HasPassive = function(id, p) return (chars[id] and chars[id].passives[p]) and 1 or 0 end,
    AddPassive = function(id, p) chars[id].passives[p] = true end,
    RemovePassive = function(id, p) chars[id].passives[p] = nil end,
    HasSpell = function(id, s) return (chars[id] and chars[id].spells[s]) and 1 or 0 end,
    RemoveSpell = function(id, s) chars[id].spells[s] = nil end,
    HasActiveStatus = function(id, st) return (chars[id] and chars[id].statuses[st]) and 1 or 0 end,
    ApplyStatus = function(id, st) chars[id].statuses[st] = true end,
    RemoveStatus = function(id, st) chars[id].statuses[st] = nil end,
    IsInCombat = function(id) return (chars[id] and chars[id].inCombat) and 1 or 0 end,
    GetAbility = function(id) return chars[id].wisdom end,
}

local function fire(event, ...)
    for _, entry in ipairs(listeners[event] or {}) do
        entry.fn(...)
    end
end

-- Load the actual server module
dofile("Mod/Mods/GloomStalker5e/ScriptExtender/Lua/Server/GloomStalker5e.lua")

-- Test 1: Dynamic Wisdom Initiative & respec cleanup
newChar("human_gs", { wisdom = 8, passives = { DreadAmbusher = true, UmbralSight = true, UmbralSight_Invisibility = true } })
fire("LevelGameplayStarted", "ACT1", 0)
assert(not chars.human_gs.statuses.DREAD_AMBUSHER_INIT_1, "WIS 8 (-1) should grant +0 Initiative")

chars.human_gs.wisdom = 16
fire("LeveledUp", "human_gs")
assert(chars.human_gs.statuses.DREAD_AMBUSHER_INIT_3, "WIS 16 (+3) should apply DREAD_AMBUSHER_INIT_3")

chars.human_gs.wisdom = 18
fire("Equipped", "ITEM_KHALID", "human_gs")
assert(chars.human_gs.statuses.DREAD_AMBUSHER_INIT_4, "WIS 18 (+4) should apply DREAD_AMBUSHER_INIT_4")
assert(not chars.human_gs.statuses.DREAD_AMBUSHER_INIT_3, "Old INIT_3 should be removed")

-- Test 2: Umbral Sight Darkvision stacking + legacy save migration
assert(chars.human_gs.statuses.UMBRAL_SIGHT_DV_18, "Human should get 18m Darkvision")

newChar("elf_legacy", {
    wisdom = 14,
    passives = { DreadAmbusher = true, Darkvision = true, SuperiorDarkvision = true },
    spells = { Shout_UmbralCloak = true, Shout_Hide_DreadAmbusher = true, Shout_DisguiseSelf = true },
})
newChar("drow_legacy", {
    wisdom = 16,
    race = "c5f8ebdd-f4a5-4d2d-9eab-4a8d1b1dd724", -- Lolth-Sworn Drow
    passives = { DreadAmbusher = true, SuperiorDarkvision = true },
    spells = { Shout_UmbralCloak = true, Shout_DisguiseSelf = true },
})
fire("LevelGameplayStarted", "ACT1", 0)

assert(chars.elf_legacy.passives.UmbralSight, "Legacy Elf should receive UmbralSight")
assert(not chars.elf_legacy.passives.SuperiorDarkvision, "Legacy Elf should lose non-racial SuperiorDarkvision")
assert(not chars.elf_legacy.spells.Shout_UmbralCloak, "Legacy Elf should lose Shout_UmbralCloak")
assert(not chars.elf_legacy.spells.Shout_Hide_DreadAmbusher, "Legacy Elf should lose Shout_Hide_DreadAmbusher")
assert(chars.elf_legacy.spells.Shout_DisguiseSelf, "Legacy Elf should keep Shout_DisguiseSelf")
assert(chars.elf_legacy.statuses.UMBRAL_SIGHT_DV_21, "Elf (12m racial) should get 21m (+9m) Darkvision")

assert(chars.drow_legacy.passives.SuperiorDarkvision, "Drow MUST keep racial SuperiorDarkvision")
assert(chars.drow_legacy.statuses.UMBRAL_SIGHT_DV_33, "Drow (24m racial) should get 33m (+9m) Darkvision")

-- Test 3: Dread Ambusher Turn 1 + Bonus Action ignored + Extra Attack ignored + Action Surge
chars.human_gs.inCombat = true
fire("EnteredCombat", "human_gs", "COMBAT_1")
fire("TurnStarted", "human_gs")
assert(chars.human_gs.statuses.DREAD_AMBUSHER, "Turn 1 should grant DREAD_AMBUSHER (+3m speed)")
assert(not chars.human_gs.statuses.DREAD_AMBUSHER_UNLOCKED, "Should not unlock before Attack action")

-- Bonus action off-hand attack must NOT unlock Dread Ambusher
fire("UsingSpell", "human_gs", "Target_OffHandAttack", "Target", "None", 1)
assert(not chars.human_gs.statuses.DREAD_AMBUSHER_UNLOCKED, "Off-hand bonus attack must not unlock Dread Ambusher")

-- Main hand Attack action unlocks Dread Ambusher
fire("UsingSpell", "human_gs", "Target_MainHandAttack", "Target", "None", 2)
assert(chars.human_gs.statuses.DREAD_AMBUSHER_UNLOCKED, "Attack action should unlock Dread Ambusher")

-- Action Surge BEFORE spending Extra Attack
fire("CastedSpell", "human_gs", "Shout_ActionSurge", "Shout", "None", 3)

-- Extra Attack (with EXTRA_ATTACK status active) must NOT consume the 2nd Action Surge unlock prematurely
chars.human_gs.statuses.EXTRA_ATTACK = true
fire("UsingSpell", "human_gs", "Target_MainHandAttack", "Target", "None", 4)
chars.human_gs.statuses.EXTRA_ATTACK = nil

-- Use 1st Dread Ambusher attack -> removes UNLOCKED (since 2nd Attack action not taken yet), KEEPS +3m speed!
fire("CastedSpell", "human_gs", "Target_DreadAmbusher", "Target", "None", 5)
assert(not chars.human_gs.statuses.DREAD_AMBUSHER_UNLOCKED, "1st Dread Ambusher spent before 2nd Attack action")
assert(chars.human_gs.statuses.DREAD_AMBUSHER, "+3m movement MUST remain after Dread Ambusher attack")

-- Now take 2nd Attack action (from Action Surge) -> unlocks 2nd Dread Ambusher!
fire("UsingSpell", "human_gs", "Projectile_MainHandAttack", "Projectile", "None", 6)
assert(chars.human_gs.statuses.DREAD_AMBUSHER_UNLOCKED, "Action Surge Attack action should unlock 2nd Dread Ambusher")

-- Use 2nd Dread Ambusher -> removes UNLOCKED, still keeps +3m speed until TurnEnded
fire("CastedSpell", "human_gs", "Projectile_DreadAmbusher", "Projectile", "None", 7)
assert(not chars.human_gs.statuses.DREAD_AMBUSHER_UNLOCKED, "2nd Dread Ambusher spent")
assert(chars.human_gs.statuses.DREAD_AMBUSHER, "+3m movement still active until end of turn")

-- Turn 1 ends -> cleans up DREAD_AMBUSHER
fire("TurnEnded", "human_gs")
assert(not chars.human_gs.statuses.DREAD_AMBUSHER, "TurnEnded should remove DREAD_AMBUSHER")

-- Turn 2 -> no Dread Ambusher
fire("TurnStarted", "human_gs")
fire("UsingSpell", "human_gs", "Target_MainHandAttack", "Target", "None", 8)
assert(not chars.human_gs.statuses.DREAD_AMBUSHER, "Turn 2 should not apply DREAD_AMBUSHER")
assert(not chars.human_gs.statuses.DREAD_AMBUSHER_UNLOCKED, "Turn 2 should not unlock Dread Ambusher")
fire("LeftCombat", "human_gs", "COMBAT_1")
chars.human_gs.inCombat = false

-- Test 4: Initiating combat from stealth with an Attack action
nowMs = 20000
fire("UsingSpell", "human_gs", "Projectile_MainHandAttack", "Projectile", "None", 9)
nowMs = 20500
chars.human_gs.inCombat = true
fire("EnteredCombat", "human_gs", "COMBAT_2")
fire("TurnStarted", "human_gs")
assert(chars.human_gs.statuses.DREAD_AMBUSHER, "Ambush Turn 1 should grant +3m movement")
assert(chars.human_gs.statuses.DREAD_AMBUSHER_UNLOCKED, "Ambush attack initiating combat should immediately unlock Dread Ambusher")
fire("LeftCombat", "human_gs", "COMBAT_2")
chars.human_gs.inCombat = false

-- Test 5: Umbral Sight reveal expiry re-check respects toggle
chars.human_gs.statuses.UMBRAL_SIGHT_TOGGLED_ON = true
fire("StatusRemoved", "human_gs", "FAERIE_FIRE", "ENEMY", 10)
assert(chars.human_gs.statuses.UMBRAL_SIGHT_RECHECK, "Expiring Faerie Fire with toggle ON should trigger UMBRAL_SIGHT_RECHECK")
chars.human_gs.statuses.UMBRAL_SIGHT_RECHECK = nil
chars.human_gs.statuses.UMBRAL_SIGHT_TOGGLED_ON = nil
fire("StatusRemoved", "human_gs", "FAERIE_FIRE", "ENEMY", 11)
assert(not chars.human_gs.statuses.UMBRAL_SIGHT_RECHECK, "Expiring Faerie Fire with toggle OFF must not trigger re-check")

-- Test 6: Console command executes cleanly
consoleCommands.gs5e("gs5e", "status")
consoleCommands.gs5e("gs5e", "sync")

print("ALL 6 LUA TEST SUITES PASSED!")
