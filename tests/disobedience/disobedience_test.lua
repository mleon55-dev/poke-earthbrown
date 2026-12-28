-- Disobedience side effects, autorun inside mGBA 0.11. run.py prepends a CFG
-- table (scenario, symbols, stub bytes, roll sites, log and screenshot folder).
--
-- Fixture: a new game with no badges, and a level 30 Rattata whose original
-- Trainer name is changed, so it obeys like a traded Pokemon (obedience level
-- 10). Slot 0 holds the move the script selects, slot 1 the only other move. The
-- foe is a level 40 Pidgey that only knows Splash and has no contact Ability.
-- Weather and semi-invulnerable cases use a level 40 Persian instead, which is
-- faster than Rattata, so its Rain Dance, Fly or Dive comes first.
--
-- Only setup (new game, party, wild battle) calls game functions. The battle then
-- runs through its normal obedience, move and effect handlers on button presses.
-- Chance rolls are decided by writing gRngValue as Random() is entered from a
-- named function, so the handlers themselves are not touched.
--
-- IsMonDisobedient rolls, with level 30 and obedience level 10. "Random() & 255":
--   roll 1: (40 * r) >> 8 < 10 obeys, so 0 obeys and 255 disobeys.
--   roll 2: the same test; 0 uses a random move, 255 falls through.
--   random move: roll 3 is Random() & 3, the slot; 1 is the only usable one.
--   otherwise: roll 3 below 20 is a nap, 20-39 hits itself, 40+ loafs, and
--   roll 4 (loafing only) picks the message.
--
-- Records, one per line. "phase" is 1 while the player's first move runs.
--   msg|phase|text                              each new battle message
--   rand|phase|return address|forced            each Random() call made by game logic
--   gate|link flag|queued byte|move             entry to IsMonDisobedient
--   jump|pending...|called move                 entry to Cmd_jumptocalledmove
--   hit|pending...                              entry to Cmd_accuracycheck
--   effect|queued byte|move                     each Cmd_seteffectwithchance
--   after|...                                   when the player's move has finished
--   menu|status0|status1|hp0|hp1                each time the game asks the player to act
-- "pending..." is what a move script can leave before the obedience check:
-- queued effect byte, damage multiplier, computed power, move type and the
-- markers that let a move hit airborne (1) or underwater (4) targets.

local MAILBOX, STUB, SCRATCH = 0x0203FC00, 0x0203FD00, 0x0203FE00 -- unused top of EWRAM
local A, B, RIGHT, LEFT, UP, DOWN, START = 1, 2, 16, 32, 64, 128, 8
local S = CFG.sym

local PIDGEY, RATTATA, PERSIAN = 16, 19, 53
local TACKLE, DOUBLE_EDGE, POISON_STING, EMBER, SPLASH, SUPERPOWER, OVERHEAT = 33, 38, 40, 52, 150, 276, 315
local GUST, FLY, SURF, FLAIL, RAIN_DANCE, FACADE = 16, 19, 57, 175, 240, 263
local ERUPTION, DIVE, WEATHER_BALL = 284, 291, 311
local FLAG_SYS_POKEMON_GET = 0x828
local BATTLE_TYPE_LINK = 1 << 1
local MOVE_EFFECT_BYTE = 3 -- index into gBattleCommunication
local MON_DATA_OT_NAME, MON_DATA_STATUS = 7, 55
local POISON = 0x08
local DMG_MULTIPLIER, DYNAMIC_TYPE = 0x0E, 0x13 -- in BattleScripting and BattleStruct
local BATTLE_MON_SIZE = 0x58
local STAGES, PP, HP, STATUS1 = 0x18, 0x24, 0x28, 0x4C
local STAT_ATK, STAT_DEF, STAT_SPATK = 1, 2, 4
local OT_NAME = {0xCE, 0xCC, 0xBB, 0xBE, 0xBF, 0xFF} -- "TRADE"

local SETUP_SEED, BATTLE_SEED = 0x5EED0001, 0x1234ABCD

local OBEY, RANDOM_MOVE = {0}, {255, 0, 1}
local NAP, SELF_HIT, LOAF = {255, 255, 0}, {255, 255, 25}, {255, 255, 100, 0}

local function case(chosen, other, obey, extra)
    local c = {chosen = chosen, other = other, obey = obey}
    for k, v in pairs(extra or {}) do c[k] = v end
    return c
end

local RAIN = {foe = PERSIAN, foeMove = RAIN_DANCE}
local AIRBORNE = {foe = PERSIAN, foeMove = FLY}
local DIVING = {foe = PERSIAN, foeMove = DIVE}
local POISONED = {status = POISON}

-- "ref-*" runs the replacement after a selected move that leaves nothing behind.
-- Then come the reproducers and the controls.
local SCENARIOS = {
    ["ref-tackle"] = case(SPLASH, TACKLE, RANDOM_MOVE),
    ["ref-tackle-psn"] = case(SPLASH, TACKLE, RANDOM_MOVE, POISONED),
    ["ref-tackle-air"] = case(SPLASH, TACKLE, RANDOM_MOVE, AIRBORNE),
    ["ref-tackle-dive"] = case(SPLASH, TACKLE, RANDOM_MOVE, DIVING),
    ["ref-tackle-rain"] = case(SPLASH, TACKLE, RANDOM_MOVE, RAIN),
    ["ref-eruption"] = case(SPLASH, ERUPTION, RANDOM_MOVE),
    ["flail-tackle"] = case(FLAIL, TACKLE, RANDOM_MOVE),
    ["flail-eruption"] = case(FLAIL, ERUPTION, RANDOM_MOVE),
    ["facade-tackle"] = case(FACADE, TACKLE, RANDOM_MOVE, POISONED),
    ["gust-tackle"] = case(GUST, TACKLE, RANDOM_MOVE, AIRBORNE),
    ["surf-tackle"] = case(SURF, TACKLE, RANDOM_MOVE, DIVING),
    ["weatherball-tackle"] = case(WEATHER_BALL, TACKLE, RANDOM_MOVE, RAIN),
    ["replace-flail"] = case(SPLASH, FLAIL, RANDOM_MOVE),
    ["replace-facade"] = case(SPLASH, FACADE, RANDOM_MOVE, POISONED),
    ["replace-gust"] = case(SPLASH, GUST, RANDOM_MOVE, AIRBORNE),
    ["replace-weatherball"] = case(SPLASH, WEATHER_BALL, RANDOM_MOVE, RAIN),
    ["obey-gust"] = case(GUST, TACKLE, OBEY, AIRBORNE),
    ["link-gust"] = case(GUST, TACKLE, RANDOM_MOVE, {link = true, foe = PERSIAN, foeMove = FLY}),
    ["overheat-tackle"] = case(OVERHEAT, TACKLE, RANDOM_MOVE),
    ["superpower-tackle"] = case(SUPERPOWER, TACKLE, RANDOM_MOVE),
    ["doubleedge-tackle"] = case(DOUBLE_EDGE, TACKLE, RANDOM_MOVE),
    ["poisonsting-tackle"] = case(POISON_STING, TACKLE, RANDOM_MOVE),
    ["obey-overheat"] = case(OVERHEAT, TACKLE, OBEY),
    ["obey-poisonsting"] = case(POISON_STING, TACKLE, OBEY),
    ["replace-superpower"] = case(OVERHEAT, SUPERPOWER, RANDOM_MOVE),
    ["replace-ember"] = case(POISON_STING, EMBER, RANDOM_MOVE),
    ["loaf"] = case(OVERHEAT, TACKLE, LOAF),
    ["self-hit"] = case(OVERHEAT, TACKLE, SELF_HIT),
    ["nap"] = case(OVERHEAT, TACKLE, NAP),
    -- The battle is flagged as a link battle at the obedience check, with the
    -- rolls that would otherwise pick the other move still armed.
    ["link-overheat"] = case(OVERHEAT, TACKLE, RANDOM_MOVE, {link = true}),
    ["link-poisonsting"] = case(POISON_STING, TACKLE, RANDOM_MOVE, {link = true}),
}

local scenario = assert(SCENARIOS[CFG.scenario], "unknown scenario")

local out = assert(io.open(CFG.log, "w"))
local function log(...)
    local fields = {...}
    for i, v in ipairs(fields) do fields[i] = tostring(v) end
    out:write(table.concat(fields, "|"), "\n")
    out:flush()
end

local function wait(n)
    for _ = 1, n do coroutine.yield() end
end

local function press(key, after)
    emu:setKeys(key)
    wait(3)
    emu:setKeys(0)
    wait(after or 20)
end

local shots = 0
local function shot(name)
    shots = shots + 1
    emu:screenshot(string.format("%s/%02d-%s.png", CFG.dir, shots, name))
end

local function cb2() return emu:read32(S.gMain + 4) end
local function isCb2(name) return cb2() == S[name] + 1 end

---------------------------------------------------------------------------
-- Battle messages
---------------------------------------------------------------------------
local PUNCTUATION = {[0x00] = " ", [0xAB] = "!", [0xAC] = "?", [0xAD] = ".", [0xAE] = "-",
                     [0xB4] = "'", [0xB8] = ",", [0x1B] = "e", [0xFE] = " ", [0xFA] = " ", [0xFB] = " "}

local function message()
    local text = {}
    for i = 0, 119 do
        local c = emu:read8(S.gDisplayedStringBattle + i)
        if c == 0xFF then break end
        if c >= 0xBB and c <= 0xD4 then text[#text + 1] = string.char(65 + c - 0xBB)
        elseif c >= 0xD5 and c <= 0xEE then text[#text + 1] = string.char(97 + c - 0xD5)
        elseif c >= 0xA1 and c <= 0xAA then text[#text + 1] = string.char(48 + c - 0xA1)
        else text[#text + 1] = PUNCTUATION[c] or "" end
    end
    return table.concat(text)
end

local battleStarted, phase, moved, lastMessage = false, 0, false, ""
local function watchMessages()
    if not battleStarted or not isCb2("BattleMainCB2") then return end
    local text = message()
    if text ~= lastMessage then
        lastMessage = text
        log("msg", phase, text)
    end
end

local function mon(battler, offset) return S.gBattleMons + BATTLE_MON_SIZE * battler + offset end
local function status(battler) return emu:read32(mon(battler, STATUS1)) end
local function hp(battler) return emu:read16(mon(battler, HP)) end
local function stage(battler, stat) return emu:read8(mon(battler, STAGES + stat)) end
local function queued() return emu:read8(S.gBattleCommunication + MOVE_EFFECT_BYTE) end
local function currentMove() return emu:read16(S.gCurrentMove) end
local function pending()
    return queued(), emu:read8(S.gBattleScripting + DMG_MULTIPLIER), emu:read16(S.gDynamicBasePower),
        emu:read8(emu:read32(S.gBattleStruct) + DYNAMIC_TYPE), (emu:read32(S.gHitMarker) >> 16) & 7
end

---------------------------------------------------------------------------
-- Breakpoints
---------------------------------------------------------------------------
local function setLinkFlag(on)
    local flags = emu:read32(S.gBattleTypeFlags)
    emu:write32(S.gBattleTypeFlags, on and (flags | BATTLE_TYPE_LINK) or (flags & ~BATTLE_TYPE_LINK))
end

local function within(address, range) return address >= range[1] and address < range[2] end

-- Make the next Random() return value: the inverse of ISO_RANDOMIZE1.
local function force(value)
    emu:write32(S.gRngValue, (((value << 16) - 24691) * CFG.inverse) & 0xFFFFFFFF)
end

local obeyRolls = 0

-- The value this call must return, or nil to leave the RNG alone.
local function roll(caller)
    local sites = CFG.sites
    if within(caller, sites.IsMonDisobedient) then
        obeyRolls = obeyRolls + 1
        local value = scenario.obey[obeyRolls]
        if not value then log("error", "unexpected obedience roll " .. obeyRolls) end
        return value
    end
    if within(caller, sites.Cmd_critcalc) then return 1 end -- no critical hit
    if within(caller, sites.Cmd_adjustnormaldamage) then return 0 end -- full damage
    if within(caller, sites.Cmd_adjustnormaldamage2) then return 0 end -- full self-damage
    if within(caller, sites.Cmd_accuracycheck) then return 0 end -- hit
    if within(caller, sites.Cmd_seteffectwithchance) then return 0 end -- passes any chance, even 0%
end

local function setBreakpoints()
    emu:setBreakpoint(function()
        if not battleStarted then return end
        local caller = emu:readRegister("lr") & ~1
        -- The VBlank callers advance the RNG every frame and are left out.
        for _, range in ipairs(CFG.vblank) do
            if within(caller, range) then return end
        end
        local value = phase == 1 and roll(caller) or nil
        if value then force(value) end
        log("rand", phase, string.format("%08x", caller), value or "-")
    end, S.Random)

    emu:setBreakpoint(function()
        if not battleStarted or moved then return end
        local turn = emu:read8(S.gCurrentTurnActionNumber)
        if emu:read8(S.gBattlerByTurnOrder + turn) == 0 then phase, moved = 1, true end
    end, S.HandleAction_UseMove)

    emu:setBreakpoint(function()
        if phase ~= 1 then return end
        if scenario.link then setLinkFlag(false) end
        log("after", currentMove(), emu:read16(S.gChosenMove), status(0), status(1), hp(0), hp(1),
            stage(0, STAT_ATK), stage(0, STAT_DEF), stage(0, STAT_SPATK),
            stage(1, STAT_ATK), stage(1, STAT_DEF), stage(1, STAT_SPATK),
            emu:read8(mon(0, PP)), emu:read8(mon(0, PP + 1)))
        phase = 2
    end, S.HandleAction_ActionFinished)

    emu:setBreakpoint(function()
        if phase ~= 1 then return end
        -- No command is running here, and the flag is cleared again before the
        -- next controller command, which would wait for a link partner.
        if scenario.link then setLinkFlag(true) end
        log("gate", emu:read32(S.gBattleTypeFlags) & BATTLE_TYPE_LINK, queued(), currentMove())
    end, S.IsMonDisobedient)

    emu:setBreakpoint(function()
        if phase ~= 1 then return end
        local effect, multiplier, power, moveType, markers = pending()
        log("jump", effect, multiplier, power, moveType, markers, emu:read16(S.gCalledMove))
    end, S.Cmd_jumptocalledmove)

    emu:setBreakpoint(function()
        if phase == 1 then log("hit", pending()) end
    end, S.Cmd_accuracycheck)

    emu:setBreakpoint(function()
        if phase == 1 then log("effect", queued(), currentMove()) end
    end, S.Cmd_seteffectwithchance)

    if scenario.link then
        emu:setBreakpoint(function() if phase == 1 then setLinkFlag(false) end end, S.PrepareBufferDataTransfer)
    end
end

---------------------------------------------------------------------------
-- Setup
---------------------------------------------------------------------------
local function waitFor(what, limit, predicate)
    for _ = 1, limit do
        if predicate() then return end
        coroutine.yield()
    end
    shot("timeout")
    error(string.format("timed out waiting for %s (callback2=%08x, message=%s)", what, cb2(), lastMessage))
end

local function call(name, ...)
    local args = {...}
    emu:write32(MAILBOX, S[name] + 1)
    for i = 1, 8 do emu:write32(MAILBOX + 4 * i, args[i] or 0) end
    emu:write32(MAILBOX + 36, emu:read32(S.gMain)) -- callback1 to restore
    emu:write32(MAILBOX + 44, 0)
    emu:write32(S.gMain, STUB + 1)
    waitFor(name, 600, function() return emu:read32(MAILBOX + 44) == 1 end)
    return emu:read32(MAILBOX + 40)
end

local function newGame()
    -- With no save file, play through the title screen and opening speech.
    wait(700)
    for i = 1, 1500 do
        if isCb2("CB2_Overworld") then break end
        press(i % 6 == 0 and START or A, 20)
    end
    waitFor("overworld", 3000, function() return isCb2("CB2_Overworld") end)
    wait(180)
end

local function startBattle()
    emu:write32(S.gRngValue, SETUP_SEED) -- same personalities and IVs on every ROM
    call("FlagSet", FLAG_SYS_POKEMON_GET)
    call("ZeroPlayerPartyMons")
    call("ScriptGiveMon", RATTATA, 30)
    for i, byte in ipairs(OT_NAME) do emu:write8(SCRATCH + i - 1, byte) end
    call("SetMonData", S.gPlayerParty, MON_DATA_OT_NAME, SCRATCH)
    if scenario.status then
        emu:write32(SCRATCH + 8, scenario.status)
        call("SetMonData", S.gPlayerParty, MON_DATA_STATUS, SCRATCH + 8)
    end
    call("SetMonMoveSlot", S.gPlayerParty, scenario.chosen, 0)
    call("SetMonMoveSlot", S.gPlayerParty, scenario.other, 1)
    call("SetMonMoveSlot", S.gPlayerParty, 0, 2)
    call("SetMonMoveSlot", S.gPlayerParty, 0, 3)
    call("CreateScriptedWildMon", scenario.foe or PIDGEY, 40, 0)
    for i = 0, 3 do call("SetMonMoveSlot", S.gEnemyParty, scenario.foeMove or SPLASH, i) end
    emu:write32(S.gRngValue, BATTLE_SEED)
    battleStarted = true
    call("StartScriptedWildBattle")
    waitFor("battle", 2000, function() return isCb2("BattleMainCB2") end)
end

---------------------------------------------------------------------------
-- Actions, through the ordinary battle menus
---------------------------------------------------------------------------
local function awaitingAction()
    return isCb2("BattleMainCB2")
        and emu:read32(S.gBattlerControllerFuncs) == S.HandleInputChooseAction + 1
end

-- B advances any message that waits for a button.
local function toActionMenu()
    for _ = 1, 100 do
        for _ = 1, 90 do
            if awaitingAction() then wait(30) return end
            coroutine.yield()
        end
        press(B, 1)
    end
    shot("no-action-menu")
    error("battle never asked for an action; last message: " .. lastMessage)
end

local function chooseMove()
    press(LEFT) press(UP) press(A)
    waitFor("move menu", 300, function()
        return emu:read32(S.gBattlerControllerFuncs) == S.HandleInputChooseMove + 1
    end)
    press(LEFT) press(UP) press(A, 10)
end

local function run()
    for _ = 1, 12 do
        press(LEFT) press(UP) press(DOWN) press(RIGHT) press(A, 30)
        for _ = 1, 100 do
            if isCb2("CB2_Overworld") then break end
            if awaitingAction() then break end
            press(B, 20)
        end
        if isCb2("CB2_Overworld") then break end
        wait(30)
    end
    waitFor("overworld after running", 3000, function() return isCb2("CB2_Overworld") end)
    wait(120)
    log("end", emu:read8(S.gBattleOutcome))
end

local main = coroutine.create(function()
    wait(1)
    for i, byte in ipairs(CFG.stub) do emu:write8(STUB + i - 1, byte) end
    newGame()
    setBreakpoints()
    startBattle()
    toActionMenu()
    log("menu", status(0), status(1), hp(0), hp(1))
    chooseMove()
    wait(30)
    toActionMenu()
    log("menu", status(0), status(1), hp(0), hp(1))
    shot("menu-after-move")
    run()
end)

local finished = false
log("started", 1)
callbacks:add("frame", function()
    if finished then return end
    watchMessages()
    local ok, err = coroutine.resume(main)
    if not ok then log("error", err) end
    if not ok or coroutine.status(main) == "dead" then
        finished = true
        log("done", 1)
    end
end)
