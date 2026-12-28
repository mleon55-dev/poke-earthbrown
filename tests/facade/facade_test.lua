-- Facade trainer AI scoring, autorun inside mGBA 0.11. run.py prepends a CFG
-- table (cases, symbols, stub bytes, function ranges and the log path).
--
-- One ordinary single trainer battle per ROM, played from the battle menus. The
-- trainer is Youngster Ben, patched in the emulator's copy of the ROM to carry
-- one Zigzagoon read from EWRAM. The player has a level 50 Lapras using Splash.
-- Each turn is one case. The trainer AI decides through its normal path
-- (OpponentHandleChooseMove, BattleAI_SetupAIData, BattleAI_ChooseMoveOrAction).
-- As BattleAI_ChooseMoveOrAction is entered, the script writes the case's two
-- statuses, move order and AI flags, and restores both HP and the foe's PP.
--
-- Chance rolls are decided by writing gRngValue as Random() is entered from:
--   BattleAI_SetupAIData           0, both simulated damage rolls are 100%
--   BattleAI_ChooseMoveOrAction    the case's tie-break index
--   AtkCanceller_UnableToUseMove   1, no full paralysis and no thaw
--   Cmd_critcalc 1 (none), Cmd_adjustnormaldamage 0, Cmd_accuracycheck 0 (hit)
--
-- Log lines, n being the case number:
--   score|n|ai flags|move 1|move 2|score 1|score 2|score 3|score 4
--   chosen|n|move            the trainer's move as its turn starts
--   exec|n|multiplier|user status
--                            at damage calculation; absent if the move never ran
--   hp|n|lost                player HP lost to the trainer's action

local MAILBOX, STUB, PARTY = 0x0203FC00, 0x0203FD00, 0x0203FE00 -- unused top of EWRAM
local A, B, RIGHT, LEFT, UP, START = 1, 2, 16, 32, 64, 8
local S = CFG.sym

local ZIGZAGOON, LAPRAS = 288, 131
local SPLASH = 150
local FLAG_SYS_POKEMON_GET = 0x828
local TRAINER_YOUNGSTER_BEN, TRAINER_SIZE = 89, 0x28
local BATTLE_MON_SIZE, MOVES, PP, HP, MAX_HP, STATUS1 = 0x58, 0x0C, 0x24, 0x28, 0x2C, 0x4C
local AI_IN_RESOURCES, AI_SCORE, AI_FLAGS = 0x14, 0x04, 0x0C
local DMG_MULTIPLIER = 0x0E -- in BattleScripting
local FOE, PLAYER = 1, 0

local SETUP_SEED, BATTLE_SEED = 0x5EED0001, 0x1234ABCD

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

local function cb2() return emu:read32(S.gMain + 4) end
local function isCb2(name) return cb2() == S[name] + 1 end

local function mon(battler, offset) return S.gBattleMons + BATTLE_MON_SIZE * battler + offset end
local function hp(battler) return emu:read16(mon(battler, HP)) end

---------------------------------------------------------------------------
-- Breakpoints
---------------------------------------------------------------------------
local battleStarted = false
local current, decisions, acting = nil, 0, false

local function within(address, range) return address >= range[1] and address < range[2] end

-- Make the next Random() return value: the inverse of ISO_RANDOMIZE1.
local function force(value)
    emu:write32(S.gRngValue, (((value << 16) - 24691) * CFG.inverse) & 0xFFFFFFFF)
end

local function thinking()
    return emu:read32(emu:read32(S.gBattleResources) + AI_IN_RESOURCES)
end

local function logScores()
    local ai = thinking()
    local case = CFG.cases[current]
    local scores = {}
    for i = 0, 3 do scores[#scores + 1] = emu:read8(ai + AI_SCORE + i) end
    log("score", current, case.flags, emu:read16(mon(FOE, MOVES)), emu:read16(mon(FOE, MOVES + 2)),
        table.unpack(scores))
end

local function setBreakpoints()
    emu:setBreakpoint(function()
        if not battleStarted then return end
        local caller = emu:readRegister("lr") & ~1
        local sites = CFG.sites
        if within(caller, sites.BattleAI_SetupAIData) then force(0)
        elseif within(caller, sites.BattleAI_ChooseMoveOrAction) then
            -- The tie-break is the last step of a decision: scores are final.
            if current then
                logScores()
                force(CFG.cases[current].tie)
            end
        elseif within(caller, sites.AtkCanceller_UnableToUseMove) then force(1)
        elseif within(caller, sites.Cmd_critcalc) then force(1)
        elseif within(caller, sites.Cmd_adjustnormaldamage) then force(0)
        elseif within(caller, sites.Cmd_accuracycheck) then force(0)
        end
    end, S.Random)

    emu:setBreakpoint(function()
        decisions = decisions + 1
        current = CFG.cases[decisions] and decisions or nil
        if not current then return end
        local case = CFG.cases[current]
        for slot, move in ipairs(case.moves) do
            emu:write16(mon(FOE, MOVES + 2 * (slot - 1)), move)
            emu:write8(mon(FOE, PP + slot - 1), 15)
        end
        emu:write32(mon(FOE, STATUS1), case.user)
        emu:write32(mon(PLAYER, STATUS1), case.target)
        for battler = 0, 1 do emu:write16(mon(battler, HP), emu:read16(mon(battler, MAX_HP))) end
        emu:write32(thinking() + AI_FLAGS, case.flags)
    end, S.BattleAI_ChooseMoveOrAction)

    local before
    emu:setBreakpoint(function()
        if not current then return end
        local battler = emu:read8(S.gBattlerByTurnOrder + emu:read8(S.gCurrentTurnActionNumber))
        if battler ~= FOE then return end
        acting, before = true, hp(PLAYER)
        log("chosen", current, emu:read16(S.gChosenMoveByBattler + 2 * FOE))
    end, S.HandleAction_UseMove)

    emu:setBreakpoint(function()
        if not acting or emu:read8(S.gBattlerAttacker) ~= FOE then return end
        log("exec", current, emu:read8(S.gBattleScripting + DMG_MULTIPLIER), emu:read32(mon(FOE, STATUS1)))
    end, S.Cmd_damagecalc)

    emu:setBreakpoint(function()
        if not acting then return end
        acting = false
        log("hp", current, before - hp(PLAYER))
    end, S.HandleAction_ActionFinished)
end

---------------------------------------------------------------------------
-- Setup
---------------------------------------------------------------------------
local function waitFor(what, limit, predicate)
    for _ = 1, limit do
        if predicate() then return end
        coroutine.yield()
    end
    emu:screenshot(CFG.dir .. "/timeout.png")
    error(string.format("timed out waiting for %s (callback2=%08x)", what, cb2()))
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

-- One custom moveset Pokemon: iv, level, species, four moves.
local function patchTrainer()
    emu:write16(PARTY, 0)
    emu:write16(PARTY + 2, 40)
    emu:write16(PARTY + 4, ZIGZAGOON)
    for move, id in ipairs({CFG.cases[1].moves[1], CFG.cases[1].moves[2], 0, 0}) do
        emu:write16(PARTY + 4 + 2 * move, id)
    end
    local entry = S.gTrainers + TRAINER_SIZE * TRAINER_YOUNGSTER_BEN
    local function patch(offset, value)
        emu.memory.cart0:write8(entry - 0x08000000 + offset, value)
        assert(emu:read8(entry + offset) == value, "trainer patch did not take")
    end
    assert(emu:read8(entry + 0x18) == 0, "not a single battle trainer")
    patch(0x00, 1) -- F_TRAINER_PARTY_CUSTOM_MOVESET
    for i = 0x10, 0x17 do patch(i, 0) end -- no items
    patch(0x20, 1) -- partySize
    for i = 0, 3 do patch(0x24 + i, (PARTY >> (8 * i)) & 0xFF) end
end

local function startBattle()
    emu:write32(S.gRngValue, SETUP_SEED) -- same personalities and IVs on every ROM
    call("FlagSet", FLAG_SYS_POKEMON_GET)
    call("ZeroPlayerPartyMons")
    call("ScriptGiveMon", LAPRAS, 50, 0)
    call("SetMonMoveSlot", S.gPlayerParty, SPLASH, 0)
    patchTrainer()
    emu:write16(S.gTrainerBattleOpponent_A, TRAINER_YOUNGSTER_BEN)
    emu:write32(S.gRngValue, BATTLE_SEED)
    battleStarted = true
    call("StartTrainerBattle")
    waitFor("battle", 2000, function() return isCb2("BattleMainCB2") end)
end

local function controller(name)
    return emu:read32(S.gBattlerControllerFuncs) == S[name] + 1
end

local function awaitingAction()
    return isCb2("BattleMainCB2") and controller("HandleInputChooseAction")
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
    emu:screenshot(CFG.dir .. "/no-action-menu.png")
    error("battle never asked for an action")
end

local main = coroutine.create(function()
    wait(1)
    for i, byte in ipairs(CFG.stub) do emu:write8(STUB + i - 1, byte) end
    newGame()
    setBreakpoints()
    startBattle()
    for _ = 1, #CFG.cases do
        toActionMenu()
        press(LEFT) press(UP) press(A)
        waitFor("move menu", 300, function() return controller("HandleInputChooseMove") end)
        press(LEFT) press(UP) press(A, 30)
    end
    toActionMenu()
    log("finished", decisions)
end)

local finished = false
log("started", 1)
callbacks:add("frame", function()
    if finished then return end
    local ok, err = coroutine.resume(main)
    if not ok then log("error", err) end
    if not ok or coroutine.status(main) == "dead" then
        finished = true
        log("done", 1)
    end
end)
