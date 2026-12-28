-- Trainer AI weather scoring, autorun inside mGBA 0.11. run.py prepends a CFG
-- table (session, rows, symbols, stub bytes, log and screenshot folder).
--
-- Fixture: a new game and a trainer battle. The trainer's table entry is
-- patched in the emulator's copy of the ROM to read its party from EWRAM, with
-- AI flags 7 (bad move, viability, try to faint) and no items. "singles" and
-- "turns" use Youngster Ben with one Pokemon; "doubles" uses the Twins with two.
--
-- "singles" and "doubles": one battle per ROM. A savestate is taken as the
-- player's Pokemon is sent out, before the AI has decided anything. Each row
-- loads it, writes the row's battle state as BattleAI_SetupAIData is entered,
-- and reads the scores the normal AI decision produced. An "execute" row also
-- lets the turn play out, to show what the engine's move does in that state.
--
-- "turns": no battle state is written. The player changes the weather with its
-- own moves and the AI decides again each turn.
--
-- Controlled RNG, written to gRngValue as Random() is entered:
--   BattleAI_SetupAIData          the doubles target flank (row.target)
--   Cmd_get_ability               the species guess for a two-Ability target
--                                 (1 = first Ability, 0 = second)
--   Cmd_if_random_less_than       row.roll, or 255 so no "less than" branch is taken
--   BattleAI_ChooseMoveOrAction   0, so a tie takes the lowest move slot
--
-- tests/movehistoryai/run.py drives this script too. Its rows may also write the
-- AI's record of the target's moves (lastMove, history, partyIndex, firstTurn),
-- and its turns may switch the player's Pokemon.
--
-- Records, one per line:
--   history|slot|moves|party index  the AI's record of a player slot's moves
--   lookup|kind|battler|move|input|output|script advance|unpoisoned byte
--   row|name
--   saw|battler|move|value         what get_weather left for the next if_equal
--   decide|battler|weather|score0|score1|score2|score3|target|random calls
--   chosen|battler|move
--   mon|tag|battler|hp|maxhp|species|ability|type1|type2|speed
--   msg|text

local MAILBOX, STUB, PARTY = 0x0203FC00, 0x0203FD00, 0x0203FE00 -- unused top of EWRAM
local A, B, START, RIGHT, LEFT, UP, DOWN = 1, 2, 8, 16, 32, 64, 128
local S = CFG.sym

local FLAG_SYS_POKEMON_GET = 0x828
local TRAINER_SIZE, TRAINER_MON_SIZE = 0x28, 16
local BATTLE_MON_SIZE = 0x58
local SPEED, MOVES, ABILITY, TYPE1, TYPE2, HP, MAXHP = 0x06, 0x0C, 0x20, 0x21, 0x22, 0x28, 0x2C
local WEATHER_DURATION = 0x28 -- in struct WishFutureKnock
local AI_STRUCT, AI_HISTORY = 0x14, 0x18 -- pointers in struct BattleResources
local HISTORY_PARTY_IDS = 0x2D           -- EarthBrown's addition to struct BattleHistory
local DISABLE_SIZE, IS_FIRST_TURN = 0x1C, 0x16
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
local function watchMessages()
    if not battleStarted or not isCb2("BattleMainCB2") then return end
    local text = message()
    if text ~= lastMessage then
        lastMessage = text
        log("msg", text)
    end
end

---------------------------------------------------------------------------
-- Battle state
---------------------------------------------------------------------------
local function mon(battler, offset) return S.gBattleMons + BATTLE_MON_SIZE * battler + offset end
local battlers = CFG.session == "doubles" and 4 or 2
local aiBattlers = CFG.session == "doubles" and {1, 3} or {1}

local function logMons(tag)
    for battler = 0, battlers - 1 do
        log("mon", tag, battler, emu:read16(mon(battler, HP)), emu:read16(mon(battler, MAXHP)),
            emu:read16(mon(battler, 0)), emu:read8(mon(battler, ABILITY)), emu:read8(mon(battler, TYPE1)),
            emu:read8(mon(battler, TYPE2)), emu:read16(mon(battler, SPEED)))
    end
end

local function applyRow(row)
    if row.weather then
        emu:write16(S.gBattleWeather, row.weather)
        emu:write8(S.gWishFutureKnock + WEATHER_DURATION, 5)
    end
    -- A preloaded history belongs to the Pokemon in the slot now, before any
    -- row.partyIndex stands in for a switch.
    if row.history then
        local history = emu:read32(emu:read32(S.gBattleResources) + AI_HISTORY)
        for slot, moves in pairs(row.history) do
            for i = 1, 8 do emu:write16(history + 16 * slot + 2 * (i - 1), moves[i] or 0) end
            if CFG.stampHistory then
                emu:write8(history + HISTORY_PARTY_IDS + slot, emu:read16(S.gBattlerPartyIndexes + 4 * slot))
            end
        end
    end
    for battler, move in pairs(row.lastMove or {}) do emu:write16(S.gLastMoves + 2 * battler, move) end
    for battler, index in pairs(row.partyIndex or {}) do
        emu:write16(S.gBattlerPartyIndexes + 2 * battler, index)
    end
    for battler, value in pairs(row.firstTurn or {}) do
        emu:write8(S.gDisableStructs + DISABLE_SIZE * battler + IS_FIRST_TURN, value)
    end
    for battler, state in pairs(row.mons or {}) do
        if state.species then emu:write16(mon(battler, 0), state.species) end
        if state.ability then emu:write8(mon(battler, ABILITY), state.ability) end
        if state.types then
            emu:write8(mon(battler, TYPE1), state.types[1])
            emu:write8(mon(battler, TYPE2), state.types[2])
        end
        if state.speed then emu:write16(mon(battler, SPEED), state.speed) end
        if state.hp then
            emu:write16(mon(battler, HP), emu:read16(mon(battler, MAXHP)) * state.hp // 100)
        end
        if state.moves then
            for slot = 1, 4 do emu:write16(mon(battler, MOVES + 2 * (slot - 1)), state.moves[slot] or 0) end
        end
    end
end

---------------------------------------------------------------------------
-- Breakpoints
---------------------------------------------------------------------------
local row, applied, decided, randoms = nil, false, {}, 0
local weatherPending = false

local function within(address, range) return address >= range[1] and address < range[2] end

-- Make the next Random() return value: the inverse of ISO_RANDOMIZE1.
local function force(value)
    emu:write32(S.gRngValue, (((value << 16) - 24691) * CFG.inverse) & 0xFFFFFFFF)
end

local function aiStruct() return emu:read32(emu:read32(S.gBattleResources) + AI_STRUCT) end

local function logHistory()
    local history = emu:read32(emu:read32(S.gBattleResources) + AI_HISTORY)
    for slot = 0, 1 do
        local moves = {}
        for i = 0, 7 do moves[#moves + 1] = emu:read16(history + 16 * slot + 2 * i) end
        log("history", slot, table.concat(moves, ","), emu:read8(history + HISTORY_PARTY_IDS + slot))
    end
end

-- Only run.py of tests/movehistoryai/ asks for these symbols. Watches the AI
-- commands that index the move table: the move ID that goes in, what comes out
-- and how far the script advances. A row.typeLast replaces the target's last
-- move between the power lookup and the type lookup.
local POISON = 0xEE -- no move has this effect, power or type
local MOVES_COUNT, BATTLE_MOVE_SIZE = 355, 12
local pending

-- offset is the looked-up field's place in struct BattleMove.
local function startLookup(kind, offset)
    if not row then return end
    local ai = aiStruct()
    pending = {kind = kind, at = emu:read32(S.sAIScriptPtr), move = emu:read16(ai + 2),
               input = emu:read32(ai + 8), natural = "-"}
    -- For an ID past the table, mark the byte an unchecked lookup would read,
    -- so that it cannot pass by happening to hold the right value.
    if pending.input >= MOVES_COUNT then
        local address = S.gBattleMoves + BATTLE_MOVE_SIZE * pending.input + offset
        pending.address, pending.natural = address, emu:read8(address)
        emu.memory.cart0:write8(address - 0x08000000, POISON)
        assert(emu:read8(address) == POISON, "lookup poison did not take")
    end
end

-- Called as the command after a lookup is entered.
local function finishLookup()
    if not pending then return end
    log("lookup", pending.kind, emu:read8(S.gBattlerAttacker), pending.move, pending.input,
        emu:read32(aiStruct() + 8), emu:read32(S.sAIScriptPtr) - pending.at, pending.natural)
    if pending.address then emu.memory.cart0:write8(pending.address - 0x08000000, pending.natural) end
    pending = nil
end

local function setLookupBreakpoints()
    -- The effect lookup has many callers; watch the Fly and Dig rule's.
    emu:setBreakpoint(function()
        local at = emu:read32(S.sAIScriptPtr)
        if at >= S.AI_CV_SemiInvulnerable5 and at < S.AI_CV_SemiInvulnerable_TryEncourage then
            startLookup("effect", 0)
        end
    end, S.Cmd_get_move_effect_from_result)

    emu:setBreakpoint(function()
        startLookup("power", 1)
        if row and row.typeLast then
            emu:write16(S.gLastMoves + 2 * emu:read8(S.gBattlerTarget), row.typeLast)
        end
    end, S.Cmd_get_move_power_from_result)

    emu:setBreakpoint(function() startLookup("type", 2) end, S.Cmd_get_move_type_from_result)

    -- The commands after the lookups; Cmd_if_equal is hooked below.
    for _, name in ipairs({"Cmd_if_not_equal", "Cmd_if_in_bytes", "Cmd_if_not_in_bytes"}) do
        emu:setBreakpoint(finishLookup, S[name])
    end
end

local function setBreakpoints()
    if S.Cmd_get_move_effect_from_result then setLookupBreakpoints() end

    emu:setBreakpoint(function()
        if not row then return end
        if not applied then
            applyRow(row)
            applied = true
        end
    end, S.BattleAI_SetupAIData)

    emu:setBreakpoint(function() weatherPending = true end, S.Cmd_get_weather)

    emu:setBreakpoint(function()
        finishLookup()
        if not weatherPending then return end
        weatherPending = false
        local ai = aiStruct()
        log("saw", emu:read8(S.gBattlerAttacker), emu:read16(ai + 2), emu:read32(ai + 8))
    end, S.Cmd_if_equal)

    emu:setBreakpoint(function()
        if not row then return end
        local caller = emu:readRegister("lr") & ~1
        local sites = CFG.sites
        if within(caller, sites.BattleAI_SetupAIData) then
            force(row.target or 0)
        elseif within(caller, sites.Cmd_get_ability) then
            force(row.foeGuess or 1)
        elseif within(caller, sites.Cmd_if_random_less_than) then
            force(row.roll or 255)
        elseif within(caller, sites.BattleAI_ChooseMoveOrAction) then
            force(0)
            local ai, battler = aiStruct(), emu:read8(S.gActiveBattler)
            local scores = {}
            for slot = 0, 3 do scores[#scores + 1] = emu:read8(ai + 4 + slot) end
            log("decide", battler, emu:read16(S.gBattleWeather), scores[1], scores[2], scores[3], scores[4],
                emu:read8(S.gBattlerTarget), randoms)
            logMons("decide")
            logHistory()
            decided[battler] = true
        end
        randoms = randoms + 1
    end, S.Random)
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
    -- With no save file, play through the title screen and opening speech.
    wait(700)
    for i = 1, 1500 do
        if isCb2("CB2_Overworld") then break end
        press(i % 6 == 0 and START or A, 20)
    end
    waitFor("overworld", 3000, function() return isCb2("CB2_Overworld") end)
    wait(180)
end

local function patchTrainer()
    for i, member in ipairs(CFG.foes) do
        local at = PARTY + (i - 1) * TRAINER_MON_SIZE
        emu:write16(at, 0)
        emu:write16(at + 2, member.level)
        emu:write16(at + 4, member.species)
        for move = 1, 4 do emu:write16(at + 6 + 2 * (move - 1), member.moves[move] or 0) end
    end
    local entry = S.gTrainers + TRAINER_SIZE * CFG.trainer
    local function patch(offset, value)
        emu.memory.cart0:write8(entry - 0x08000000 + offset, value)
        assert(emu:read8(entry + offset) == value, "trainer patch did not take")
    end
    assert(emu:read8(entry + 0x18) == (battlers == 4 and 1 or 0), "wrong kind of trainer")
    patch(0x00, 1) -- F_TRAINER_PARTY_CUSTOM_MOVESET
    for i = 0, 7 do patch(0x10 + i, 0) end -- items
    for i = 0, 3 do patch(0x1C + i, (7 >> (8 * i)) & 0xFF) end -- aiFlags
    patch(0x20, #CFG.foes)
    for i = 0, 3 do patch(0x24 + i, (PARTY >> (8 * i)) & 0xFF) end
end

local function startBattle()
    emu:write32(S.gRngValue, SETUP_SEED) -- same personalities and IVs on every ROM
    call("FlagSet", FLAG_SYS_POKEMON_GET)
    call("ZeroPlayerPartyMons")
    for _, member in ipairs(CFG.players) do call("ScriptGiveMon", member.species, member.level, 0) end
    for slot, member in ipairs(CFG.players) do
        for i = 1, 4 do
            call("SetMonMoveSlot", S.gPlayerParty + (slot - 1) * 100, member.moves[i] or 0, i - 1)
        end
    end
    patchTrainer()
    emu:write16(S.gTrainerBattleOpponent_A, CFG.trainer)
    emu:write32(S.gRngValue, BATTLE_SEED)
    battleStarted = true
    call("StartTrainerBattle")
    waitFor("battle", 2000, function() return isCb2("BattleMainCB2") end)
end

---------------------------------------------------------------------------
-- Actions
---------------------------------------------------------------------------
local function controller(battler, name)
    return emu:read32(S.gBattlerControllerFuncs + 4 * battler) == S[name] + 1
end

local function awaitingAction()
    return isCb2("BattleMainCB2") and controller(0, "HandleInputChooseAction")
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
    error("battle never asked for an action; last message: " .. lastMessage)
end

local function chooseMove(slot)
    toActionMenu()
    press(LEFT) press(UP) press(A)
    waitFor("move menu", 300, function() return controller(0, "HandleInputChooseMove") end)
    press(LEFT) press(UP)
    if slot % 2 == 1 then press(RIGHT) end
    if slot >= 2 then press(DOWN) end
    press(A, 10)
end

-- B advances any message that waits for a button and does nothing on the
-- action menu.
local function advanceUntil(what, predicate)
    for _ = 1, 100 do
        for _ = 1, 90 do
            if predicate() then return end
            coroutine.yield()
        end
        press(B, 1)
    end
    emu:screenshot(CFG.dir .. "/timeout.png")
    error(string.format("timed out waiting for %s (message=%s)", what, lastMessage))
end

local function awaitDecisions()
    advanceUntil("AI decision", function()
        for _, battler in ipairs(aiBattlers) do
            if not decided[battler] then return false end
        end
        return true
    end)
    wait(40) -- the choice reaches gChosenMoveByBattler on a later frame
    for _, battler in ipairs(aiBattlers) do
        log("chosen", battler, emu:read16(S.gChosenMoveByBattler + 2 * battler))
    end
end

-- The player's second Pokemon replaces the first.
local function switchMon()
    toActionMenu()
    press(LEFT) press(DOWN) press(A)
    waitFor("party menu", 600, function() return not isCb2("BattleMainCB2") end)
    wait(90)
    press(DOWN) press(A, 40) press(A, 10)
    waitFor("return to battle", 900, function() return isCb2("BattleMainCB2") end)
end

local function newRow(spec)
    row, applied, decided, randoms, weatherPending = spec, false, {}, 0, false
    log("row", spec.name)
end

---------------------------------------------------------------------------
-- Sessions
---------------------------------------------------------------------------
local function playRows()
    advanceUntil("send out", function() return lastMessage:find("^Go!") ~= nil end)
    local state = emu:saveStateBuffer()
    assert(state and #state > 0, "no savestate")
    for _, spec in ipairs(CFG.rows) do
        assert(emu:loadStateBuffer(state), "savestate did not load")
        lastMessage = ""
        newRow(spec)
        awaitDecisions()
        if spec.execute then
            chooseMove(0)
            row = {name = spec.name} -- write nothing more; keep the fixed rolls
            applied, decided = true, {}
            toActionMenu()
            logMons("after")
            log("weather", emu:read16(S.gBattleWeather))
        end
    end
end

local main = coroutine.create(function()
    wait(1)
    for i, byte in ipairs(CFG.stub) do emu:write8(STUB + i - 1, byte) end
    newGame()
    setBreakpoints()
    if CFG.session == "turns" then
        newRow(CFG.rows[1])
        startBattle()
        awaitDecisions()
        for i = 2, #CFG.rows do
            local previous = CFG.rows[i - 1]
            if not previous.switch then chooseMove(previous.playerSlot) end
            newRow(CFG.rows[i])
            if previous.switch then switchMon() end
            awaitDecisions()
        end
    else
        startBattle()
        playRows()
    end
    emu:screenshot(CFG.dir .. "/end.png")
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
