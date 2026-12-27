-- Evolution move-learning test, autorun inside mGBA 0.11. run.py prepends a CFG
-- table (scenario, symbols, stub bytes, log and save folder).
--
-- Only setup (new game, party, bag) calls game functions. A Metapod one level
-- short of evolving, with four moves, is raised by using a Rare Candy from the
-- Bag, so the evolution and Butterfree's Confusion prompt run through the normal
-- flow. Everything after setup is button presses with fixed frame timing.
--
-- The script runs the same inputs on every ROM, also when the screen is black,
-- and only records what happened. run.py judges the log and the screenshots.

local MAILBOX, STUB = 0x0203FC00, 0x0203FD00 -- unused top of EWRAM
local A, B, START, UP, DOWN = 1, 2, 8, 64, 128
local S = CFG.sym

local METAPOD, RARE_CANDY, FLAG_SYS_POKEMON_GET = 11, 68, 0x828
local TACKLE, STRING_SHOT, HARDEN, GROWL = 33, 81, 106, 45
local MON_DATA_SPECIES, MON_DATA_MOVE1, MON_DATA_PP1, MON_DATA_LEVEL = 11, 13, 17, 56
local TASK_SIZE, NUM_TASKS = 40, 16

-- evolution_scene.c task states
local WAIT_CYCLE_MON_SPRITE, START_BG, STATE_CANCEL, REPLACE_MOVE = 8, 5, 17, 22
local HANDLE_YES_NO, SHOW_MOVE_SELECT, CONFIRM_STOP = 4, 5, 11

local out = assert(io.open(CFG.log, "w"))
local function log(key, value)
    out:write(key, "=", tostring(value), "\n")
    out:flush()
end

local frame = 0
local function wait(n)
    for _ = 1, n do coroutine.yield() end
end

local function hold(keys, frames)
    emu:setKeys(keys)
    wait(frames)
end

local function press(key, after)
    hold(key, 3)
    emu:setKeys(0)
    wait(after or 20)
end

local shots = 0
local function shot(label)
    shots = shots + 1
    local name = string.format("%02d-%s.png", shots, label)
    emu:screenshot(CFG.dir .. "/" .. name)
    log("shot_" .. label, name)
end

local function cb2() return emu:read32(S.gMain + 4) end
local function isCb2(name) return cb2() == S[name] + 1 end

local function findTask(name)
    for i = 0, NUM_TASKS - 1 do
        local task = S.gTasks + TASK_SIZE * i
        if emu:read8(task + 4) == 1 and emu:read32(task) == S[name] + 1 then return task end
    end
end

local function evoData(n)
    local task = findTask("Task_EvolutionScene")
    if task then return emu:read16(task + 8 + 2 * n) end
end

local function evoState() return evoData(0) end

-- "delete" is "Delete a move to make room?", "stop" is "Stop learning?"
local function prompt(which)
    return isCb2("CB2_EvolutionSceneUpdate") and evoState() == REPLACE_MOVE
        and evoData(6) == HANDLE_YES_NO
        and evoData(7) == (which == "delete" and SHOW_MOVE_SELECT or CONFIRM_STOP)
end

local function yesNoCursor() return emu:read8(S.gBattleCommunication + 1) end

local function describe()
    return string.format("callback2=%08x evo_state=%s learn_state=%s", cb2(),
        tostring(evoState()), tostring(evoData(6)))
end

local function waitFor(what, limit, predicate)
    for n = 0, limit do
        if predicate() then return n end
        coroutine.yield()
    end
    shot("timeout")
    error(string.format("timed out waiting for %s (%s)", what, describe()))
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

-- Press a button every so often until a condition holds. The condition is
-- checked before each press, so no press lands on the screen being waited for.
local function pressUntil(key, what, predicate)
    for _ = 1, 80 do
        if predicate() then return end
        press(key, 40)
    end
    shot("timeout")
    error(string.format("never reached %s (%s)", what, describe()))
end

local function fieldIdle()
    return isCb2("CB2_Overworld") and emu:read8(S.sLockFieldControls) == 0
        and not findTask("Task_StartMenuHandleInput")
end

local function record(prefix)
    local function get(field) return call("GetMonData3", S.gPlayerParty, field, 0) end
    local moves, pp = {}, {}
    for i = 0, 3 do
        moves[#moves + 1] = get(MON_DATA_MOVE1 + i)
        pp[#pp + 1] = get(MON_DATA_PP1 + i)
    end
    log(prefix .. "_species", get(MON_DATA_SPECIES))
    log(prefix .. "_level", get(MON_DATA_LEVEL))
    log(prefix .. "_moves", table.concat(moves, ","))
    log(prefix .. "_pp", table.concat(pp, ","))
end

---------------------------------------------------------------------------
-- Setup and the Rare Candy
---------------------------------------------------------------------------
local function newGame()
    wait(700)
    for i = 1, 1500 do
        if isCb2("CB2_Overworld") then break end
        press(i % 6 == 0 and START or A, 20)
    end
    waitFor("overworld", 3000, function() return isCb2("CB2_Overworld") end)
    wait(180)
    call("FlagSet", FLAG_SYS_POKEMON_GET)
    call("ZeroPlayerPartyMons")
    call("ScriptGiveMon", METAPOD, 9)
    for slot, move in ipairs({TACKLE, STRING_SHOT, HARDEN, GROWL}) do
        call("SetMonMoveSlot", S.gPlayerParty, move, slot - 1)
    end
    call("AddBagItem", RARE_CANDY, 1)
    record("before")
    wait(120)
end

local function useRareCandy()
    waitFor("idle field", 600, fieldIdle)
    press(START, 40)
    press(DOWN) -- POKeMON, then BAG
    press(A, 10)
    waitFor("bag", 900, function() return isCb2("CB2_BagMenuRun") and findTask("Task_BagMenu_HandleInput") end)
    wait(60)
    press(A, 40) -- the Rare Candy, the only item
    press(A, 10) -- USE
    waitFor("party menu", 900, function()
        return isCb2("CB2_UpdatePartyMenu") and findTask("Task_HandleChooseMonInput")
    end)
    wait(90)
    press(A, 60) -- on Metapod
    pressUntil(A, "the evolution scene", function() return isCb2("CB2_EvolutionSceneUpdate") end)
end

---------------------------------------------------------------------------
-- The evolution prompts
---------------------------------------------------------------------------
-- Wait for a Yes/No prompt to take input, then photograph it.
local function reachPrompt(which, label)
    log(label .. "_latency", waitFor(label .. " prompt", 300, function() return prompt(which) end))
    wait(10)
    shot(label)
end

-- DOWN then UP must move the cursor, in memory and on screen.
local function moveCursor(label)
    press(DOWN, 12)
    log(label .. "_down", yesNoCursor())
    shot(label .. "-down")
    press(UP, 12)
    log(label .. "_up", yesNoCursor())
    shot(label .. "-up")
end

local function answerNo()
    press(DOWN, 12)
    press(A, 5)
end

-- NO at "Stop learning?" repeats the messages before "Delete a move?".
local function backToDeletePrompt()
    pressUntil(A, "the delete prompt again", function() return prompt("delete") end)
    wait(20)
    shot("delete-again")
end

-- The "Forget which move?" screen. It must take input, then slot 0 (Tackle) is
-- forgotten, or B backs out.
local function moveSelect(key)
    log("select_latency", waitFor("move selection screen", 300, function()
        return isCb2("CB2_RunPokemonSummaryScreen")
    end))
    wait(60)
    shot("select")
    press(DOWN, 30)
    log("select_down", emu:read8(S.sMoveSelectionCursorPos))
    shot("select-down")
    press(UP, 30)
    log("select_up", emu:read8(S.sMoveSelectionCursorPos))
    press(key, 5)
end

-- Advance the remaining messages, then check the Bag and field take input.
local function finish()
    pressUntil(A, "the Bag", function() return isCb2("CB2_BagMenuRun") end)
    wait(120)
    log("bag_input_task", findTask("Task_BagMenu_HandleInput") and 1 or 0)
    shot("bag")
    press(B, 10)
    waitFor("start menu after the Bag", 900, function()
        return isCb2("CB2_Overworld") and findTask("Task_StartMenuHandleInput")
    end)
    wait(60)
    shot("start-menu")
    press(B, 30)
    waitFor("idle field", 900, fieldIdle)
    press(START, 40)
    log("start_reopens", findTask("Task_StartMenuHandleInput") and 1 or 0)
    press(B, 40)
    waitFor("idle field", 900, fieldIdle)
    wait(60)
    shot("field")
    record("after")
end

local function atDeletePrompt()
    pressUntil(A, "the delete prompt", function() return prompt("delete") end)
    wait(20)
    shot("delete")
    moveCursor("delete")
end

-- Both buttons newly pressed on the same frame.
local function pressBoth() press(A + B, 5) end

-- "Stop learning?" after the trigger. Sampled again after a long idle so a
-- passing fade is not mistaken for the blackout, or the other way round.
local function stopAfterTrigger()
    reachPrompt("stop", "stop")
    wait(600)
    log("stop_still_waiting", prompt("stop") and 1 or 0)
    shot("stop-late")
    moveCursor("stop")
end

local SCENARIOS = {}

-- A+B, go back to "Delete a move?", then replace a move.
SCENARIOS["ab-replace"] = function()
    atDeletePrompt()
    pressBoth()
    stopAfterTrigger()
    answerNo()
    backToDeletePrompt()
    press(A, 5)
    moveSelect(A)
    finish()
end

-- A+B, then give up on the new move.
SCENARIOS["ab-decline"] = function()
    atDeletePrompt()
    pressBoth()
    stopAfterTrigger()
    press(A, 5)
    finish()
end

-- A+B on "Stop learning?" with YES highlighted: it must still count as NO.
SCENARIOS["ab-on-stop"] = function()
    atDeletePrompt()
    press(B, 5)
    reachPrompt("stop", "stop")
    pressBoth()
    backToDeletePrompt()
    moveCursor("delete-again")
    press(B, 5)
    reachPrompt("stop", "stop-again")
    press(A, 5)
    finish()
end

-- B one frame before A.
SCENARIOS["b-then-a"] = function()
    atDeletePrompt()
    hold(B, 1)
    hold(A + B, 3)
    emu:setKeys(0)
    stopAfterTrigger()
    press(A, 5)
    finish()
end

-- A one frame before B, then back out of the move selection screen.
SCENARIOS["a-then-b"] = function()
    atDeletePrompt()
    hold(A, 1)
    hold(A + B, 3)
    emu:setKeys(0)
    moveSelect(B)
    reachPrompt("stop", "stop")
    moveCursor("stop")
    press(A, 5)
    finish()
end

SCENARIOS["a-replace"] = function()
    atDeletePrompt()
    press(A, 5)
    moveSelect(A)
    finish()
end

SCENARIOS["b-decline"] = function()
    atDeletePrompt()
    press(B, 5)
    reachPrompt("stop", "stop")
    moveCursor("stop")
    press(A, 5)
    finish()
end

-- Hold B while the two sprites are cycling.
SCENARIOS["cancel"] = function()
    waitFor("evolution animation", 2000, function()
        local state = evoState()
        return state and state >= START_BG and state <= WAIT_CYCLE_MON_SPRITE
    end)
    shot("animation")
    emu:setKeys(B)
    waitFor("cancellation", 2000, function() return (evoState() or 0) >= STATE_CANCEL end)
    emu:setKeys(0)
    log("cancel_seen", 1)
    finish()
end

local main = coroutine.create(function()
    wait(1)
    for i, byte in ipairs(CFG.stub) do emu:write8(STUB + i - 1, byte) end
    newGame()
    useRareCandy()
    SCENARIOS[CFG.scenario]()
end)

local finished = false
log("started", 1)
callbacks:add("frame", function()
    if finished then return end
    frame = frame + 1
    local ok, err = coroutine.resume(main)
    if not ok then log("error", err) end
    if not ok or coroutine.status(main) == "dead" then
        finished = true
        log("done", 1)
    end
end)
