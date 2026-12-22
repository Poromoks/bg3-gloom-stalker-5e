-- ============================================================================
-- Gloom Stalker 5e (BG3SE Server Module v2.0.1)
-- Canonical D&D 5e (Xanathar's Guide to Everything) Dread Ambusher & Umbral Sight
-- ============================================================================

local MOD_TAG = "[GloomStalker5e]"
local DEBUG_MODE = false

local PASSIVE_DREAD_AMBUSHER = "DreadAmbusher"
local PASSIVE_UMBRAL_SIGHT = "UmbralSight"
local PASSIVE_UMBRAL_SIGHT_INVIS = "UmbralSight_Invisibility"

local STATUS_DREAD_AMBUSHER = "DREAD_AMBUSHER"
local STATUS_DREAD_AMBUSHER_UNLOCKED = "DREAD_AMBUSHER_UNLOCKED"
local STATUS_INIT_PREFIX = "DREAD_AMBUSHER_INIT_"
local MAX_INIT_BONUS = 10

local STATUS_UMBRAL_DV_18 = "UMBRAL_SIGHT_DV_18"
local STATUS_UMBRAL_DV_21 = "UMBRAL_SIGHT_DV_21"
local STATUS_UMBRAL_DV_33 = "UMBRAL_SIGHT_DV_33"
local UMBRAL_DV_STATUSES = { STATUS_UMBRAL_DV_18, STATUS_UMBRAL_DV_21, STATUS_UMBRAL_DV_33 }

local STATUS_UMBRAL_INVISIBLE = "UMBRAL_SIGHT_INVISIBLE"
local STATUS_UMBRAL_TOGGLED_ON = "UMBRAL_SIGHT_TOGGLED_ON"
local STATUS_UMBRAL_RECHECK = "UMBRAL_SIGHT_RECHECK"

local REVEAL_STATUSES = {
    SEE_INVISIBILITY_REVEAL = true,
    FAERIE_FIRE = true,
    BRANDING_SMITE = true,
}

-- Races that natively grant Superior Darkvision (24m / 80 ft in BG3).
-- Used during existing-save migration so we never strip racial SuperiorDarkvision.
local SUPERIOR_DARKVISION_RACES = {
    ["4f5d1434-5175-4fa9-b7dc-ab24fba37929"] = true, -- Drow
    ["c5f8ebdd-f4a5-4d2d-9eab-4a8d1b1dd724"] = true, -- Lolth-Sworn Drow
    ["4d30b4f9-7bb2-4fc2-a7bc-080f116e325a"] = true, -- Seldarine Drow
    ["fe584d14-71ea-4bee-8ba0-99f780d4c957"] = true, -- Duergar
    ["3560f4a2-c0b8-4f8b-baf8-6b6eaef0c160"] = true, -- Deep Gnome
}

-- Attack-action spells that may not declare a WeaponAttack SpellRoll directly
-- on the parent stat entry (e.g. Shove, Throw, Commander's Strike, Smokepowder Arrow).
local EXTRA_ATTACK_ACTION_SPELLS = {
    Throw_Throw = true,
    Target_Shove = true,
    RAW_Target_Shove_Player_Push = true,
    RAW_Target_Shove_Player_Prone = true,
    Target_CommandersStrike = true,
    Projectile_ArrowOfSmokepowder = true,
    Projectile_ArcaneShot_SeekingArrow = true,
    Zone_ArcaneShot_PiercingArrow = true,
}

-- Per-character combat tracking (keyed by normalized 36-char lowercase UUID)
local combatState = {}
-- Timestamp (ms) of the last Attack-action cast out of combat, to catch
-- ambush attacks that initiate combat before TurnStarted fires.
local recentAmbushAttack = {}
local AMBUSH_WINDOW_MS = 3500

local function logInfo(msg)
    Ext.Utils.Print(MOD_TAG .. " " .. tostring(msg))
end

local function logDebug(msg)
    if DEBUG_MODE then
        Ext.Utils.Print(MOD_TAG .. " [DEBUG] " .. tostring(msg))
    end
end

local function logWarn(msg)
    Ext.Utils.PrintWarning(MOD_TAG .. " " .. tostring(msg))
end

local function guard(name, fn)
    return function(...)
        local ok, err = pcall(fn, ...)
        if not ok then
            logWarn("Error in " .. name .. ": " .. tostring(err))
        end
    end
end

local function charKey(char)
    if type(char) ~= "string" or char == "" then
        return nil
    end
    if #char >= 36 then
        return char:sub(-36):lower()
    end
    return char:lower()
end

local function hasPassive(char, passive)
    return char ~= nil and char ~= "" and Osi.HasPassive(char, passive) == 1
end

local function hasStatus(char, status)
    return char ~= nil and char ~= "" and Osi.HasActiveStatus(char, status) == 1
end

local function isNativeSuperiorDarkvisionRace(char)
    local entity = Ext.Entity.Get(char)
    if not entity or not entity.Race or not entity.Race.Race then
        return false
    end
    local raceGuid = tostring(entity.Race.Race):lower()
    return SUPERIOR_DARKVISION_RACES[raceGuid] == true
end

local function getWisdomModifier(char)
    local entity = Ext.Entity.Get(char)
    if entity and entity.Stats and entity.Stats.AbilityModifiers then
        -- Abilities / AbilityModifiers: [1]=None, [2]=STR, [3]=DEX, [4]=CON, [5]=INT, [6]=WIS, [7]=CHA
        local wisMod = entity.Stats.AbilityModifiers[6]
        if type(wisMod) == "number" then
            return wisMod
        end
    end
    local score = Osi.GetAbility(char, "Wisdom")
    if type(score) == "number" then
        return math.floor((score - 10) / 2)
    end
    return 0
end

-- ============================================================================
-- Dread Ambusher: Dynamic Wisdom Modifier to Initiative
-- ============================================================================

local function clearInitiativeStatuses(char, keepStatus)
    for i = 1, MAX_INIT_BONUS do
        local st = STATUS_INIT_PREFIX .. i
        if st ~= keepStatus and hasStatus(char, st) then
            Osi.RemoveStatus(char, st)
        end
    end
end

local function syncDreadAmbusherInitiative(char)
    if not hasPassive(char, PASSIVE_DREAD_AMBUSHER) then
        clearInitiativeStatuses(char, nil)
        return
    end
    local wisMod = getWisdomModifier(char)
    -- 5e RAW: "You can give yourself a bonus to your initiative rolls equal to your Wisdom modifier."
    -- Minimum bonus is 0 (never applies a negative penalty).
    local bonus = math.max(0, math.min(MAX_INIT_BONUS, wisMod))
    local desired = bonus > 0 and (STATUS_INIT_PREFIX .. bonus) or nil
    clearInitiativeStatuses(char, desired)
    if desired and not hasStatus(char, desired) then
        Osi.ApplyStatus(char, desired, -1, 1, char)
    end
end

-- ============================================================================
-- Umbral Sight: Darkvision Range Stacking (18m / +9m -> 21m or 33m)
-- ============================================================================

local function clearUmbralDarkvisionStatuses(char, keepStatus)
    for _, st in ipairs(UMBRAL_DV_STATUSES) do
        if st ~= keepStatus and hasStatus(char, st) then
            Osi.RemoveStatus(char, st)
        end
    end
end

local function syncUmbralSightDarkvision(char)
    if not hasPassive(char, PASSIVE_UMBRAL_SIGHT) then
        clearUmbralDarkvisionStatuses(char, nil)
        if hasStatus(char, STATUS_UMBRAL_INVISIBLE) then
            Osi.RemoveStatus(char, STATUS_UMBRAL_INVISIBLE)
        end
        return
    end

    local desired = STATUS_UMBRAL_DV_18
    if hasPassive(char, "SuperiorDarkvision") then
        desired = STATUS_UMBRAL_DV_33
    elseif hasPassive(char, "Darkvision") then
        desired = STATUS_UMBRAL_DV_21
    end

    clearUmbralDarkvisionStatuses(char, desired)
    if not hasStatus(char, desired) then
        Osi.ApplyStatus(char, desired, -1, 1, char)
    end
end

-- ============================================================================
-- Existing-Save Migration (No Withers Respec Required)
-- ============================================================================

local function migrateLegacyGloomStalker(char)
    if not hasPassive(char, PASSIVE_DREAD_AMBUSHER) then
        return
    end
    if not hasPassive(char, PASSIVE_UMBRAL_SIGHT) then
        Osi.AddPassive(char, PASSIVE_UMBRAL_SIGHT)
        logInfo("Migrated existing Gloom Stalker: added UmbralSight to " .. tostring(char))
    end
    if not hasPassive(char, PASSIVE_UMBRAL_SIGHT_INVIS) then
        Osi.AddPassive(char, PASSIVE_UMBRAL_SIGHT_INVIS)
    end
    if Osi.HasSpell(char, "Shout_UmbralCloak") == 1 then
        Osi.RemoveSpell(char, "Shout_UmbralCloak", 1)
    end
    if Osi.HasSpell(char, "Shout_Hide_DreadAmbusher") == 1 then
        Osi.RemoveSpell(char, "Shout_Hide_DreadAmbusher", 1)
    end
    if hasPassive(char, "SuperiorDarkvision") and not isNativeSuperiorDarkvisionRace(char) then
        Osi.RemovePassive(char, "SuperiorDarkvision")
    end
end

local function syncCharacter(char)
    if not char or char == "" then
        return
    end
    migrateLegacyGloomStalker(char)
    syncDreadAmbusherInitiative(char)
    syncUmbralSightDarkvision(char)
end

local function syncParty()
    local players = Osi.DB_Players:Get(nil) or {}
    for _, row in pairs(players) do
        syncCharacter(row[1])
    end
end

-- ============================================================================
-- Dread Ambusher: Deterministic Turn-1 Attack Action & Action Surge Tracking
-- ============================================================================

local function hasActionPointCost(useCosts)
    if type(useCosts) ~= "string" or useCosts == "" then
        return false
    end
    for token in useCosts:gmatch("[^;]+") do
        if token:match("^%s*ActionPoint%s*:") then
            return true
        end
    end
    return false
end

local function spellRollContains(stat, needle)
    if not stat or not stat.SpellRoll then
        return false
    end
    local sr = stat.SpellRoll
    local srType = type(sr)
    if srType == "string" then
        return sr:find(needle, 1, true) ~= nil
    end
    -- In BG3SE, stat.SpellRoll is a table/userdata (e.g. { Default = "Attack(AttackType.MeleeWeaponAttack)" })
    if srType == "table" or srType == "userdata" then
        local okDef, def = pcall(function() return sr.Default end)
        if okDef and type(def) == "string" and def:find(needle, 1, true) ~= nil then
            return true
        end
        local found = false
        pcall(function()
            for _, v in pairs(sr) do
                if type(v) == "string" and v:find(needle, 1, true) ~= nil then
                    found = true
                    return
                end
            end
        end)
        return found
    end
    return false
end

local function isAttackActionSpell(spellName)
    if not spellName or spellName == "" then
        return false
    end
    if spellName == "Target_DreadAmbusher" or spellName == "Projectile_DreadAmbusher" then
        return false
    end
    local stat = Ext.Stats.Get(spellName)
    if not stat then
        return false
    end

    if not hasActionPointCost(stat.UseCosts) then
        return false
    end

    if EXTRA_ATTACK_ACTION_SPELLS[spellName] then
        return true
    end

    if spellRollContains(stat, "WeaponAttack")
        or spellRollContains(stat, "UnarmedAttack")
        or spellRollContains(stat, "ThrowAttack") then
        return true
    end

    return false
end

local function getOrRecoverTurn1State(char)
    local key = charKey(char)
    if not key then
        return nil
    end
    local state = combatState[key]
    if not state and hasStatus(char, STATUS_DREAD_AMBUSHER) then
        -- Recover state if player saved & reloaded mid-Turn-1
        state = {
            combatGuid = nil,
            firstTurnActive = true,
            firstTurnDone = false,
            charges = 1,
            unlocked = hasStatus(char, STATUS_DREAD_AMBUSHER_UNLOCKED) and 1 or 0,
        }
        combatState[key] = state
        logDebug("Recovered Turn-1 combatState after reload for " .. tostring(char))
    end
    return state
end

local function clearCombatDreadAmbusher(char)
    local key = charKey(char)
    if key then
        combatState[key] = nil
    end
    if hasStatus(char, STATUS_DREAD_AMBUSHER) then
        Osi.RemoveStatus(char, STATUS_DREAD_AMBUSHER)
    end
    if hasStatus(char, STATUS_DREAD_AMBUSHER_UNLOCKED) then
        Osi.RemoveStatus(char, STATUS_DREAD_AMBUSHER_UNLOCKED)
    end
end

local function isSpendingExtraAttack(char)
    return hasStatus(char, "EXTRA_ATTACK")
        or hasStatus(char, "EXTRA_ATTACK_2")
        or hasStatus(char, "EXTRA_ATTACK_Q")
        or hasStatus(char, "EXTRA_ATTACK_WAR_MAGIC")
end

-- ============================================================================
-- Osiris Event Listeners
-- ============================================================================

Ext.Osiris.RegisterListener("LevelGameplayStarted", 2, "after", guard("LevelGameplayStarted", function()
    syncParty()
end))

Ext.Osiris.RegisterListener("CharacterJoinedParty", 1, "after", guard("CharacterJoinedParty", function(char)
    syncCharacter(char)
end))

Ext.Osiris.RegisterListener("LeveledUp", 1, "after", guard("LeveledUp", function(char)
    syncCharacter(char)
end))

Ext.Osiris.RegisterListener("RespecCompleted", 1, "after", guard("RespecCompleted", function(char)
    syncCharacter(char)
end))

Ext.Osiris.RegisterListener("LongRestFinished", 0, "after", guard("LongRestFinished", function()
    syncParty()
end))

Ext.Osiris.RegisterListener("Equipped", 2, "after", guard("Equipped", function(_, char)
    if hasPassive(char, PASSIVE_DREAD_AMBUSHER) or hasPassive(char, PASSIVE_UMBRAL_SIGHT) then
        syncCharacter(char)
    end
end))

Ext.Osiris.RegisterListener("Unequipped", 2, "after", guard("Unequipped", function(_, char)
    if hasPassive(char, PASSIVE_DREAD_AMBUSHER) or hasPassive(char, PASSIVE_UMBRAL_SIGHT) then
        syncCharacter(char)
    end
end))

Ext.Osiris.RegisterListener("StatusApplied", 4, "after", guard("StatusApplied", function(target, status)
    -- Re-sync Wisdom Initiative if a buff/debuff changes stats (avoid recursion on our own statuses).
    if type(status) == "string"
        and not status:find("^DREAD_AMBUSHER")
        and not status:find("^UMBRAL_SIGHT")
        and hasPassive(target, PASSIVE_DREAD_AMBUSHER) then
        syncDreadAmbusherInitiative(target)
    end
end))

Ext.Osiris.RegisterListener("StatusRemoved", 4, "after", guard("StatusRemoved", function(target, status)
    if type(status) ~= "string" then
        return
    end
    -- Re-sync Wisdom Initiative when a stat-altering status wears off.
    if not status:find("^DREAD_AMBUSHER")
        and not status:find("^UMBRAL_SIGHT")
        and hasPassive(target, PASSIVE_DREAD_AMBUSHER) then
        syncDreadAmbusherInitiative(target)
    end
    -- Umbral Sight: immediately re-check darkness invisibility when a reveal status expires.
    if REVEAL_STATUSES[status]
        and hasPassive(target, PASSIVE_UMBRAL_SIGHT_INVIS)
        and hasStatus(target, STATUS_UMBRAL_TOGGLED_ON)
        and not hasStatus(target, STATUS_UMBRAL_INVISIBLE) then
        Osi.ApplyStatus(target, STATUS_UMBRAL_RECHECK, 0, 1, target)
    end
end))

Ext.Osiris.RegisterListener("EnteredCombat", 2, "after", guard("EnteredCombat", function(char, combatGuid)
    if not hasPassive(char, PASSIVE_DREAD_AMBUSHER) then
        return
    end
    syncCharacter(char)
    local key = charKey(char)
    if not key then
        return
    end
    combatState[key] = {
        combatGuid = combatGuid,
        firstTurnActive = false,
        firstTurnDone = false,
        charges = 1,
        unlocked = 0,
    }
    logDebug("EnteredCombat for " .. tostring(char) .. " (key=" .. key .. ")")
end))

Ext.Osiris.RegisterListener("TurnStarted", 1, "after", guard("TurnStarted", function(char)
    if not hasPassive(char, PASSIVE_DREAD_AMBUSHER) then
        return
    end
    if Osi.IsInCombat(char) ~= 1 then
        return
    end

    local key = charKey(char)
    if not key then
        return
    end

    local state = combatState[key]
    if not state then
        state = {
            combatGuid = nil,
            firstTurnActive = false,
            firstTurnDone = false,
            charges = 1,
            unlocked = 0,
        }
        combatState[key] = state
    end

    if not state.firstTurnDone then
        state.firstTurnActive = true
        -- Apply +3m movement speed for the entire first turn (6.0s = 1 turn).
        Osi.ApplyStatus(char, STATUS_DREAD_AMBUSHER, 6.0, 1, char)
        logDebug("Turn 1 started for " .. tostring(char) .. " -> applied DREAD_AMBUSHER")

        -- If the Gloom Stalker initiated combat with an Attack action from stealth,
        -- unlock Dread Ambusher immediately on Turn 1.
        local lastAmbush = recentAmbushAttack[key]
        if lastAmbush and (Ext.Utils.MonotonicTime() - lastAmbush) <= AMBUSH_WINDOW_MS then
            recentAmbushAttack[key] = nil
            if state.charges > state.unlocked then
                state.unlocked = state.unlocked + 1
                Osi.ApplyStatus(char, STATUS_DREAD_AMBUSHER_UNLOCKED, 6.0, 1, char)
                logDebug("Ambush attack detected -> applied DREAD_AMBUSHER_UNLOCKED")
            end
        end
    else
        if hasStatus(char, STATUS_DREAD_AMBUSHER) then
            Osi.RemoveStatus(char, STATUS_DREAD_AMBUSHER)
        end
        if hasStatus(char, STATUS_DREAD_AMBUSHER_UNLOCKED) then
            Osi.RemoveStatus(char, STATUS_DREAD_AMBUSHER_UNLOCKED)
        end
    end
end))

Ext.Osiris.RegisterListener("TurnEnded", 1, "after", guard("TurnEnded", function(char)
    local key = charKey(char)
    local state = key and combatState[key]
    if state and state.firstTurnActive then
        state.firstTurnActive = false
        state.firstTurnDone = true
        state.charges = 0
        state.unlocked = 0
        if hasStatus(char, STATUS_DREAD_AMBUSHER) then
            Osi.RemoveStatus(char, STATUS_DREAD_AMBUSHER)
        end
        if hasStatus(char, STATUS_DREAD_AMBUSHER_UNLOCKED) then
            Osi.RemoveStatus(char, STATUS_DREAD_AMBUSHER_UNLOCKED)
        end
        logDebug("Turn 1 ended for " .. tostring(char))
    end
end))

Ext.Osiris.RegisterListener("LeftCombat", 2, "after", guard("LeftCombat", function(char)
    local key = charKey(char)
    if (key and combatState[key]) or hasStatus(char, STATUS_DREAD_AMBUSHER) or hasStatus(char, STATUS_DREAD_AMBUSHER_UNLOCKED) then
        clearCombatDreadAmbusher(char)
        logDebug("LeftCombat cleanup for " .. tostring(char))
    end
end))

Ext.Osiris.RegisterListener("UsingSpell", 5, "before", guard("UsingSpell", function(caster, spell)
    if not hasPassive(caster, PASSIVE_DREAD_AMBUSHER) then
        return
    end
    local isAttack = isAttackActionSpell(spell)
    logDebug(string.format("UsingSpell: %s -> %s (isAttack=%s, inCombat=%d)",
        tostring(caster), tostring(spell), tostring(isAttack), Osi.IsInCombat(caster)))
    if not isAttack then
        return
    end

    local key = charKey(caster)
    if not key then
        return
    end

    if Osi.IsInCombat(caster) ~= 1 then
        recentAmbushAttack[key] = Ext.Utils.MonotonicTime()
        return
    end

    -- Ignore follow-up Extra Attacks within the same Attack action.
    if isSpendingExtraAttack(caster) then
        logDebug("Ignoring Extra Attack follow-up for " .. tostring(caster))
        return
    end

    local state = getOrRecoverTurn1State(caster)
    if state and state.firstTurnActive and state.charges > state.unlocked then
        state.unlocked = state.unlocked + 1
        if not hasStatus(caster, STATUS_DREAD_AMBUSHER_UNLOCKED) then
            Osi.ApplyStatus(caster, STATUS_DREAD_AMBUSHER_UNLOCKED, 6.0, 1, caster)
            logDebug("Unlocked DREAD_AMBUSHER_UNLOCKED for " .. tostring(caster))
        end
    end
end))

Ext.Osiris.RegisterListener("CastedSpell", 5, "after", guard("CastedSpell", function(caster, spell)
    if not hasPassive(caster, PASSIVE_DREAD_AMBUSHER) then
        return
    end

    local state = getOrRecoverTurn1State(caster)
    if not state or not state.firstTurnActive then
        return
    end

    if spell == "Shout_ActionSurge" then
        -- 5e RAW: Taking another Attack action on turn 1 via Action Surge grants
        -- another Dread Ambusher extra weapon attack.
        state.charges = state.charges + 1
        logDebug("Action Surge on Turn 1 -> charges=" .. tostring(state.charges))
        return
    end

    if spell == "Target_DreadAmbusher" or spell == "Projectile_DreadAmbusher" then
        state.charges = math.max(0, state.charges - 1)
        state.unlocked = math.max(0, state.unlocked - 1)
        if state.unlocked <= 0 or state.charges <= 0 then
            if hasStatus(caster, STATUS_DREAD_AMBUSHER_UNLOCKED) then
                Osi.RemoveStatus(caster, STATUS_DREAD_AMBUSHER_UNLOCKED)
            end
        end
        logDebug(string.format("Spent Dread Ambusher -> charges=%d unlocked=%d", state.charges, state.unlocked))
        -- Note: STATUS_DREAD_AMBUSHER (+3m movement) intentionally stays until TurnEnded!
    end
end))

-- ============================================================================
-- BG3SE Console Commands (!gs5e status | !gs5e sync | !gs5e debug)
-- ============================================================================

Ext.RegisterConsoleCommand("gs5e", guard("ConsoleCommand", function(_, subcmd)
    if subcmd == "sync" then
        syncParty()
        logInfo("Synced all party members.")
        return
    end
    if subcmd == "debug" then
        DEBUG_MODE = not DEBUG_MODE
        logInfo("Debug logging: " .. (DEBUG_MODE and "ON" or "OFF"))
        return
    end

    local players = Osi.DB_Players:Get(nil) or {}
    logInfo("=== Gloom Stalker 5e Party Status (v2.0.1) ===")
    for _, row in pairs(players) do
        local c = row[1]
        if hasPassive(c, PASSIVE_DREAD_AMBUSHER) or hasPassive(c, PASSIVE_UMBRAL_SIGHT) then
            local key = charKey(c)
            local wisMod = getWisdomModifier(c)
            local dv = hasStatus(c, STATUS_UMBRAL_DV_33) and "33m"
                or (hasStatus(c, STATUS_UMBRAL_DV_21) and "21m"
                or (hasStatus(c, STATUS_UMBRAL_DV_18) and "18m" or "none"))
            local invis = hasStatus(c, STATUS_UMBRAL_INVISIBLE) and "INVISIBLE" or "visible"
            local st = key and combatState[key]
            local combatStr = st and string.format("turn1=%s charges=%d unlocked=%d",
                tostring(st.firstTurnActive), st.charges, st.unlocked) or "out-of-combat"
            logInfo(string.format("  %s | WIS mod=%+d | DV=%s | Umbral=%s | %s",
                tostring(c), wisMod, dv, invis, combatStr))
        end
    end
end))

logInfo("Server module loaded (v2.0.1)")
