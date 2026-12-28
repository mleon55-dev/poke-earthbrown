-- Multi-strike contact status, autorun inside mGBA 0.11. run.py prepends a CFG
-- table (scenario, symbols, stub bytes, roll sites, log and screenshot folder).
--
-- Only setup (new game, party, wild battle) calls game functions. The battle then
-- runs through its normal move, Ability and move-effect handlers on button
-- presses. Chance rolls are decided by writing gRngValue as Random() is entered
-- from a named function, so the handlers themselves are not touched.
--
-- Records, one per line. "phase" is 1 while the player's first move runs.
--   msg|phase|text                          each new battle message
--   rand|phase|return address|forced        each Random() call made by game logic
--   hit|foe HP                              as each hit's damage is finalised
--   final|MOVE_EFFECT_BYTE|flags|counter    at each Cmd_seteffectwithchance
--   after|status0|status1|hp0|hp1           when the player's move has finished
--   menu|status0|status1|hp1                each time the game asks the player to act

local MAILBOX, STUB = 0x0203FC00, 0x0203FD00 -- unused top of EWRAM
local A, B, RIGHT, LEFT, UP, DOWN, START = 1, 2, 16, 32, 64, 128, 8
local S = CFG.sym

local RATTATA, PIKACHU, UMBREON, SHROOMISH = 19, 25, 197, 306
local DOUBLE_KICK, TACKLE, TWINEEDLE, SPLASH = 24, 33, 41, 150
local FURY_SWIPES, TRIPLE_KICK = 154, 167
local FLAG_SYS_POKEMON_GET = 0x828
local BATTLE_TYPE_LINK = 1 << 1
local MOVE_EFFECT_BYTE = 3 -- index into gBattleCommunication
local MON_SIZE, BATTLE_MON_SIZE = 100, 0x58
local STATUS1, HP = 0x4C, 0x28

local SETUP_SEED, BATTLE_SEED = 0x5EED0001, 0x1234ABCD

-- ability: the values returned to the contact Ability's rolls, in order.
--   Static: 0 activates (Random() % 3), 1 does not. Effect Spore: 0 activates
--   (% 10), then 1 picks sleep (& 3).
-- effect: the value for the move's own secondary effect roll, after the last
--   hit. 0 passes any chance, including the 1-in-100 of a 0% move; 1 passes
--   only a real chance.
local function case(move, ability, effect, foe, attacker)
    return {move = move, ability = ability, effect = effect or 0, foe = foe or PIKACHU,
            attacker = attacker or RATTATA}
end

local SCENARIOS = {
    ["double"] = case(DOUBLE_KICK, {1, 0}),
    ["fury"] = case(FURY_SWIPES, {1, 1, 1, 1, 0}),
    ["triple"] = case(TRIPLE_KICK, {1, 1, 0}),
    -- Effect Spore puts the attacker to sleep on the first hit, ending the move.
    ["spore-sleep"] = case(DOUBLE_KICK, {0, 1}, 0, SHROOMISH),
    ["double-first"] = case(DOUBLE_KICK, {0, 1}),
    ["single"] = case(TACKLE, {0}),
    ["no-static"] = case(DOUBLE_KICK, {1, 1}),
    ["synchronize"] = case(DOUBLE_KICK, {1, 0}, 1, PIKACHU, UMBREON),
    ["twineedle"] = case(TWINEEDLE, {}),
}
-- The same fixtures with the battle flagged as a link battle during the move.
for _, name in ipairs({"double", "fury", "spore-sleep", "single", "twineedle"}) do
    local copy = {link = true}
    for k, v in pairs(SCENARIOS[name]) do copy[k] = v end
    SCENARIOS["link-" .. name] = copy
end

local scenario = assert(SCENARIOS[CFG.scenario], "unknown scenario")

local out = assert(io.open(CFG.log, "w"))
local function log(...)
    local fields = {...}
    for i, v in ipairs(fields) do fields[i] = tostring(v) end
    out:write(table.concat(fields, "|"), "\n")
    out:flush()
end

local frame = 0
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

local abilityRolls, counterRolls = 0, 0

-- The value this call must return, or nil to leave the RNG alone.
local function roll(caller)
    local sites = CFG.sites
    if within(caller, sites.Cmd_critcalc) then return 1 end -- no critical hit
    if within(caller, sites.Cmd_adjustnormaldamage) then return 0 end -- full damage
    if within(caller, sites.Cmd_accuracycheck) then return 0 end -- hit
    if within(caller, sites.Cmd_setmultihitcounter) then
        counterRolls = counterRolls + 1
        return 3 -- both rolls: five hits
    end
    if within(caller, sites.AbilityBattleEffects) then
        abilityRolls = abilityRolls + 1
        local value = scenario.ability[abilityRolls]
        if not value then log("error", "unexpected Ability roll " .. abilityRolls) end
        return value
    end
    if within(caller, sites.Cmd_seteffectwithchance) then return scenario.effect end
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
        log("after", status(0), status(1), hp(0), hp(1))
        phase = 2
    end, S.HandleAction_ActionFinished)

    emu:setBreakpoint(function()
        if phase == 1 then log("hit", hp(1)) end
    end, S.Cmd_adjustnormaldamage)

    -- In a link case the move-end and effect commands see a link battle. The
    -- flag is cleared before any controller command, which would otherwise wait
    -- for a link partner, and is set only while no command is running.
    local function arm()
        if scenario.link and phase == 1 and emu:read32(S.gBattleControllerExecFlags) == 0 then setLinkFlag(true) end
    end
    emu:setBreakpoint(arm, S.Cmd_moveend)
    emu:setBreakpoint(function()
        arm()
        if phase ~= 1 then return end
        log("final", emu:read8(S.gBattleCommunication + MOVE_EFFECT_BYTE),
            emu:read32(S.gBattleTypeFlags) & BATTLE_TYPE_LINK, emu:read8(S.gMultiHitCounter))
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
    call("ScriptGiveMon", scenario.attacker, 30)
    call("SetMonMoveSlot", S.gPlayerParty, scenario.move, 0)
    call("CreateScriptedWildMon", scenario.foe, 40, 0)
    for i = 0, 3 do call("SetMonMoveSlot", S.gEnemyParty, SPLASH, i) end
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
    log("menu", status(0), status(1), hp(1))
    chooseMove()
    wait(30)
    toActionMenu()
    log("menu", status(0), status(1), hp(1))
    shot("menu-after-move")
    run()
end)

local finished = false
log("started", 1)
callbacks:add("frame", function()
    if finished then return end
    frame = frame + 1
    watchMessages()
    local ok, err = coroutine.resume(main)
    if not ok then log("error", err) end
    if not ok or coroutine.status(main) == "dead" then
        finished = true
        log("done", 1)
    end
end)
