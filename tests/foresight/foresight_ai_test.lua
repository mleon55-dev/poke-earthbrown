-- Foresight AI operand test, autorun inside mGBA 0.11. run.py prepends a CFG
-- table (the case, symbols, stub bytes, roll sites, log and screenshot folder).
--
-- Fixture: a new game and an ordinary trainer battle. The trainer's table entry
-- is patched in the emulator's copy of the ROM: a party held in EWRAM, no items,
-- aiFlags = CHECK_BAD_MOVE | CHECK_VIABILITY | TRY_TO_FAINT (7). Every foe knows
-- Tackle, Foresight and Splash, in that order. Singles use Youngster Ben,
-- doubles the Twins.
--
-- Only setup (new game, party, battle start) calls game functions. The player
-- acts from the battle menus and the foes use their own AI controller. Injected
-- cases write types and evasion into gBattleMons as the AI starts to decide;
-- "natural-*" cases write nothing and get the state from species and moves.
--
-- Chance rolls are decided by writing gRngValue as Random() is entered:
--   BattleAI_SetupAIData        the AI's target in doubles   cfg.aim
--   Cmd_if_random_less_than     Foresight's own rolls        cfg.roll
--   BattleAI_ChooseMoveOrAction tie break                    0 (first best move)
--   Cmd_accuracycheck 0 (hit), Cmd_critcalc 1 (none), damage roll 0 (full)
--
-- Records, one per line. "turn" counts each AI battler's decisions.
--   flags|turn|battler|aiFlags
--   read|turn|battler|command|operand|battler read|value   Foresight's rule only
--   roll|turn|battler                                      each of its rolls
--   state|turn|battler|target|user t1,t2,eva,status2|target t1,t2,eva,status2
--   score|turn|battler|move 0|1|2|3                        before final selection
--   cancel|turn|battler|move|target                        each move the AI runs
--   msg|turn|text
--   menu|turn|status2 of 0|status2 of 2|hp0|hp1|hp2|hp3    after the turn

local MAILBOX, STUB, PARTY = 0x0203FC00, 0x0203FD00, 0x0203FE00 -- unused top of EWRAM
local A, B, START, RIGHT, LEFT, UP, DOWN = 1, 2, 8, 16, 32, 64, 128
local S = CFG.sym

local SNORLAX, RATICATE, HAUNTER, GASTLY = 143, 20, 93, 92
local TACKLE, DOUBLE_TEAM, SPLASH, FORESIGHT = 33, 104, 150, 193
local FLAG_SYS_POKEMON_GET = 0x828
local TRAINER_YOUNGSTER_BEN, TRAINER_TWINS_ELI_ANNE, TRAINER_SIZE = 89, 484, 0x28
local TRAINER_MON_SIZE = 16 -- agbcc pads struct TrainerMonNoItemCustomMoves
local BATTLE_MON_SIZE, STAT_STAGES, TYPE1, TYPE2, HP, STATUS2 = 0x58, 0x18, 0x21, 0x22, 0x28, 0x50
local STAT_EVASION = 7
local NORMAL, GHOST = 0, 7
local STATUS2_FORESIGHT = 1 << 29
local AI_FLAGS = 7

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

local battleStarted, lastMessage = false, ""
local turns = {[1] = 0, [3] = 0} -- decisions made by each AI battler
local function turnNumber() return turns[1] end

local function watchMessages()
    if not battleStarted or not isCb2("BattleMainCB2") then return end
    local text = message()
    if text ~= lastMessage then
        lastMessage = text
        log("msg", turnNumber(), text)
    end
end

---------------------------------------------------------------------------
-- Battle state
---------------------------------------------------------------------------
local function mon(battler, offset) return S.gBattleMons + BATTLE_MON_SIZE * battler + offset end
local function hp(battler) return emu:read16(mon(battler, HP)) end
local function status2(battler) return emu:read32(mon(battler, STATUS2)) end
local function ai() return emu:read32(emu:read32(S.gBattleResources) + 0x14) end
local function considered() return emu:read16(ai() + 2) end

local function describe(battler)
    return string.format("%d,%d,%d,%d", emu:read8(mon(battler, TYPE1)), emu:read8(mon(battler, TYPE2)),
                         emu:read8(mon(battler, STAT_STAGES + STAT_EVASION)), status2(battler))
end

-- Give one battler exactly the state named: plain (Normal, evasion 6, not
-- identified) unless the case says otherwise.
local function inject(battler, state)
    state = state or {}
    emu:write8(mon(battler, TYPE1), state.t1 or NORMAL)
    emu:write8(mon(battler, TYPE2), state.t2 or NORMAL)
    emu:write8(mon(battler, STAT_STAGES + STAT_EVASION), state.evasion or 6)
    local s = status2(battler) & ~STATUS2_FORESIGHT
    if state.identified then s = s | STATUS2_FORESIGHT end
    emu:write32(mon(battler, STATUS2), s)
end

---------------------------------------------------------------------------
-- Breakpoints
---------------------------------------------------------------------------
local function within(address, range) return address >= range[1] and address < range[2] end

-- Make the next Random() return value: the inverse of ISO_RANDOMIZE1.
local function force(value)
    emu:write32(S.gRngValue, (((value << 16) - 24691) * CFG.inverse) & 0xFFFFFFFF)
end

local function actor() return emu:read8(S.gActiveBattler) end

local function logDecision()
    local battler, target = actor(), emu:read8(S.gBattlerTarget)
    local turn = turns[battler]
    log("state", turn, battler, target, describe(battler), describe(target))
    local scores = {}
    for i = 0, 3 do scores[#scores + 1] = emu:read8(ai() + 4 + i) end
    log("score", turn, battler, table.unpack(scores))
end

local function setBreakpoints()
    emu:setBreakpoint(function()
        if not battleStarted then return end
        local caller = emu:readRegister("lr") & ~1
        local sites = CFG.sites
        if within(caller, sites.BattleAI_ChooseMoveOrAction) then
            logDecision()
            force(0)
        elseif within(caller, sites.BattleAI_SetupAIData) then force(CFG.aim)
        elseif within(caller, sites.Cmd_if_random_less_than) then
            if considered() == FORESIGHT then log("roll", turns[actor()], actor()) end
            force(CFG.roll)
        elseif within(caller, sites.Cmd_accuracycheck) then force(0)
        elseif within(caller, sites.Cmd_critcalc) then force(1)
        elseif within(caller, sites.Cmd_adjustnormaldamage) then force(0)
        end
    end, S.Random)

    emu:setBreakpoint(function()
        if not battleStarted then return end
        local battler = actor()
        turns[battler] = turns[battler] + 1
        -- The AI picks the next turn's move before the last "menu" record.
        if not CFG.inject or turns[battler] > #CFG.moves then return end
        for _, player in ipairs(CFG.doubles and {0, 2} or {0}) do
            inject(player, CFG.inject[player])
        end
        inject(battler, CFG.inject[battler])
    end, S.BattleAI_SetupAIData)

    emu:setBreakpoint(function()
        log("flags", turns[actor()], actor(), emu:read32(ai() + 0x0C))
    end, S.BattleAI_ChooseMoveOrAction)

    -- Which battler Foresight's rule reads: the operand byte of each command.
    local function read(command, resolve)
        emu:setBreakpoint(function()
            if considered() ~= FORESIGHT then return end
            local operand = emu:read8(emu:read32(S.sAIScriptPtr) + 1)
            local battler, value = resolve(operand)
            log("read", turns[actor()], actor(), command, operand, battler, value)
        end, S["Cmd_" .. command])
    end
    local function attacker() return emu:read8(S.gBattlerAttacker) end
    local function target() return emu:read8(S.gBattlerTarget) end
    -- get_type: 0 target type1, 1 user type1, 2 target type2, 3 user type2.
    read("get_type", function(operand)
        local battler = operand % 2 == 1 and attacker() or target()
        return battler, emu:read8(mon(battler, operand >= 2 and TYPE2 or TYPE1))
    end)
    -- if_stat_level_more_than: AI_USER is 1, AI_TARGET is 0.
    read("if_stat_level_more_than", function(operand)
        local battler = operand == 1 and attacker() or target()
        return battler, emu:read8(mon(battler, STAT_STAGES + STAT_EVASION))
    end)

    emu:setBreakpoint(function()
        if not battleStarted then return end
        local attacker = emu:read8(S.gBattlerAttacker)
        if attacker % 2 == 1 then
            log("cancel", turns[attacker], attacker, emu:read16(S.gCurrentMove), emu:read8(S.gBattlerTarget))
        end
    end, S.Cmd_attackcanceler)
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
    wait(700)
    for i = 1, 1500 do
        if isCb2("CB2_Overworld") then break end
        press(i % 6 == 0 and START or A, 20)
    end
    waitFor("overworld", 3000, function() return isCb2("CB2_Overworld") end)
    wait(180)
end

local trainer = CFG.doubles and TRAINER_TWINS_ELI_ANNE or TRAINER_YOUNGSTER_BEN

local function patchTrainer()
    local members = CFG.doubles and 2 or 1
    for i = 1, members do
        local at = PARTY + (i - 1) * TRAINER_MON_SIZE
        emu:write16(at, 0)
        emu:write16(at + 2, 30)
        emu:write16(at + 4, CFG.foe == "gastly" and GASTLY or RATICATE)
        for move, id in ipairs({TACKLE, FORESIGHT, SPLASH, 0}) do emu:write16(at + 4 + 2 * move, id) end
    end
    local entry = S.gTrainers + TRAINER_SIZE * trainer
    local function patch(offset, value)
        emu.memory.cart0:write8(entry - 0x08000000 + offset, value)
        assert(emu:read8(entry + offset) == value, "trainer patch did not take")
    end
    assert(emu:read8(entry + 0x18) == (CFG.doubles and 1 or 0), "unexpected battle style")
    patch(0x00, 1) -- F_TRAINER_PARTY_CUSTOM_MOVESET
    for i = 0x10, 0x17 do patch(i, 0) end -- no items
    for i = 0, 3 do patch(0x1C + i, (AI_FLAGS >> (8 * i)) & 0xFF) end
    patch(0x20, members) -- partySize
    for i = 0, 3 do patch(0x24 + i, (PARTY >> (8 * i)) & 0xFF) end
end

local function startBattle()
    emu:write32(S.gRngValue, SETUP_SEED) -- same personalities and IVs on every ROM
    call("FlagSet", FLAG_SYS_POKEMON_GET)
    call("ZeroPlayerPartyMons")
    local species = CFG.player == "haunter" and HAUNTER or SNORLAX
    for slot = 1, CFG.doubles and 2 or 1 do
        call("ScriptGiveMon", species, 50, 0)
        for i, move in ipairs({SPLASH, DOUBLE_TEAM, 0, 0}) do
            call("SetMonMoveSlot", S.gPlayerParty + (slot - 1) * 100, move, i - 1)
        end
    end
    patchTrainer()
    emu:write16(S.gTrainerBattleOpponent_A, trainer)
    emu:write32(S.gRngValue, BATTLE_SEED)
    battleStarted = true
    call("StartTrainerBattle")
    waitFor("battle", 2000, function() return isCb2("BattleMainCB2") end)
end

---------------------------------------------------------------------------
-- Actions, through the ordinary battle menus
---------------------------------------------------------------------------
local function controller(battler, name)
    return emu:read32(S.gBattlerControllerFuncs + 4 * battler) == S[name] + 1
end

-- B advances any message that waits for a button.
local function toActionMenu(battler)
    for _ = 1, 100 do
        for _ = 1, 90 do
            if isCb2("BattleMainCB2") and controller(battler, "HandleInputChooseAction") then
                wait(30)
                return
            end
            coroutine.yield()
        end
        press(B, 1)
    end
    emu:screenshot(CFG.dir .. "/no-action-menu.png")
    error("battle never asked for an action; last message: " .. lastMessage)
end

local function chooseMove(battler, slot)
    toActionMenu(battler)
    press(LEFT) press(UP) press(A)
    waitFor("move menu", 300, function() return controller(battler, "HandleInputChooseMove") end)
    press(LEFT) press(UP)
    if slot == 1 then press(RIGHT) end
    press(A, 10)
end

local function main()
    assert(emu:read32(STUB) == 0, "stub area not clear")
    for i, byte in ipairs(CFG.stub) do emu:write8(STUB + i - 1, byte) end
    newGame()
    setBreakpoints()
    startBattle()
    -- CFG.moves: the player's move slot each turn (0 Splash, 1 Double Team).
    for turn, slot in ipairs(CFG.moves) do
        chooseMove(0, slot)
        if CFG.doubles then chooseMove(2, slot) end
        -- The turn is over when the player is asked again.
        wait(60)
        toActionMenu(0)
        log("menu", turn, status2(0), status2(2), hp(0), hp(1), hp(2), hp(3))
    end
    emu:screenshot(CFG.dir .. "/end.png")
    log("done", 1)
end

local co = coroutine.create(main)
callbacks:add("frame", function()
    watchMessages()
    if coroutine.status(co) == "dead" then return end
    local ok, problem = coroutine.resume(co)
    if not ok then
        log("error", problem)
        log("done", 0)
    end
end)
log("started", 1)
