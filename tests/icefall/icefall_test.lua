-- Icefall Cave cracked ice test, autorun inside mGBA 0.11. run.py prepends a CFG
-- table (scenario, phase, symbols, code ranges, stub bytes, log and folder).
--
-- Only setup (new game, party, items, warp) calls game functions. Every tile
-- change is made by walking, running or cycling with held buttons, and every
-- battle is started by the game's own encounter check. The encounter rolls are
-- the one thing controlled: breakpoints answer the Random() calls made from
-- wild_encounter.c, and that file's private rate roll, with a value that fails
-- the check, or passes it while an encounter is armed. No handler or battle
-- code is patched.

local MAILBOX, STUB = 0x0203FC00, 0x0203FD00 -- unused top of EWRAM
local A, B, SELECT, START, RIGHT, LEFT, UP, DOWN = 1, 2, 4, 8, 16, 32, 64, 128
local S = CFG.sym

local MAP_OFFSET = 7
local MAP_GROUP, MAP_1F, MAP_B1F = 1, 111, 112
local THIN, CRACKED, HOLE = 0x359, 0x35A, 0x35B
local FLAG_SYS_POKEMON_GET, FLAG_SYS_B_DASH = 0x828, 0x82F
local VAR_TEMP_1, VAR_REPEL_STEP_COUNT = 0x4001, 0x4020
local MEWTWO, MOVE_PSYCHIC, ITEM_BICYCLE = 150, 94, 360
local TASK_SIZE, NUM_TASKS = 40, 16
-- sIcefallCaveIceCoords, in order: entry i uses flag i.
local ICE = {{8, 3}, {10, 5}, {15, 5}, {8, 9}, {9, 9}, {16, 9}, {8, 10}, {9, 10}, {8, 14}}

local out = assert(io.open(CFG.log, "w"))
local function log(key, value)
    out:write(key, "=", tostring(value), "\n")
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

local function cb2() return emu:read32(S.gMain + 4) end
local function isCb2(name) return cb2() == S[name] + 1 end

local shots = 0
local function shot(name)
    shots = shots + 1
    emu:screenshot(string.format("%s/%s-%02d-%s.png", CFG.dir, CFG.phase, shots, name))
end

local function waitFor(what, limit, predicate)
    for _ = 1, limit do
        if predicate() then return end
        coroutine.yield()
    end
    shot("timeout")
    error(string.format("timed out waiting for %s (callback2=%08x)", what, cb2()))
end

local function check(ok, message)
    if not ok then
        shot("failed")
        error(message)
    end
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

---------------------------------------------------------------------------
-- Observed state
---------------------------------------------------------------------------
local function sb1() return emu:read32(S.gSaveBlock1Ptr) end
local function mapNum() return emu:read8(sb1() + 4), emu:read8(sb1() + 5) end

local function playerObject()
    return S.gObjectEvents + 36 * emu:read8(S.gPlayerAvatar + 5)
end

-- The destination tile of the current step (what PlayerGetDestCoords returns).
local function position()
    local obj = playerObject()
    return emu:read16(obj + 0x10) - MAP_OFFSET, emu:read16(obj + 0x12) - MAP_OFFSET
end

local function at(x, y)
    local px, py = position()
    return px == x and py == y
end

local function tile(x, y)
    local width, map = emu:read32(S.VMap), emu:read32(S.VMap + 8)
    return emu:read16(map + 2 * (x + MAP_OFFSET + width * (y + MAP_OFFSET))) & 0x3FF
end

local function flag(id) return (emu:read8(sb1() + 0x0EE0 + id // 8) >> (id % 8)) & 1 end
local function var(id) return emu:read16(sb1() + 0x1000 + 2 * (id - 0x4000)) end
local function locked() return emu:read8(S.sLockFieldControls) end
local function transition() return emu:read8(S.gPlayerAvatar + 3) end

local function findTask(name)
    for i = 0, NUM_TASKS - 1 do
        local task = S.gTasks + TASK_SIZE * i
        if emu:read8(task + 4) == 1 and emu:read32(task) == S[name] + 1 then return task end
    end
end

-- "callback:state/iceX,iceY" of the per-step field task.
local function stepTask()
    local task = findTask("Task_RunPerStepCallback")
    if not task then return "none" end
    local function data(i) return emu:read16(task + 8 + 2 * i) end
    return string.format("%d:%d/%d,%d", data(0), data(1), data(4) - MAP_OFFSET, data(5) - MAP_OFFSET)
end

local function idle()
    return isCb2("CB2_Overworld") and locked() == 0 and transition() == 0
        and (emu:read8(S.gPaletteFade + 7) & 0x80) == 0
end

local function rest()
    waitFor("player at rest", 1500, idle)
    wait(30)
    waitFor("player still at rest", 1500, idle)
end

-- Ice state of the 1F map: one letter per puzzle tile, T thin, C cracked, H hole.
local function ice()
    local group, num = mapNum()
    if group ~= MAP_GROUP or num ~= MAP_1F then return "-" end
    local letters = {}
    for _, c in ipairs(ICE) do
        local id = tile(c[1], c[2])
        letters[#letters + 1] = id == THIN and "T" or id == CRACKED and "C" or id == HOLE and "H" or "?"
    end
    return table.concat(letters)
end

local function flags()
    local bits = {}
    for i = 1, #ICE do bits[#bits + 1] = flag(i) end
    return table.concat(bits)
end

local function snapshot(label)
    local group, num = mapNum()
    local x, y = position()
    log(label, string.format("map:%d.%d,pos:%d;%d,ice:%s,flags:%s,temp1:%d,locked:%d,task:%s",
        group, num, x, y, ice(), flags(), var(VAR_TEMP_1), locked(), stepTask()))
    shot(label)
end

-- One line per frame in which anything relevant changed.
local traced, tracing = nil, false
local function trace()
    if not tracing then return end
    local group, num = mapNum()
    local x, y = position()
    local field = isCb2("CB2_Overworld")
    local state = string.format("cb2=%s map=%d.%d pos=%d,%d ice=%s flags=%s temp1=%d locked=%d task=%s",
        field and "field" or "other", group, num, x, y, field and ice() or "-", flags(),
        var(VAR_TEMP_1), locked(), stepTask())
    if state ~= traced then
        traced = state
        log(string.format("trace%06d", frame), state)
    end
end

---------------------------------------------------------------------------
-- Encounter control
---------------------------------------------------------------------------
local INVERSE = 0xEEB9EB65 -- of the LCRNG multiplier, mod 2^32
-- Make the next LCRNG step on a state word return this value.
local function answer(state, increment, value)
    emu:write32(state, (((value << 16) - increment) * INVERSE) & 0xFFFFFFFF)
end

local armed, battles, controlled = false, 0, false

-- 1599 is above every encounter chance (1599 % 100 = 99, 1599 % 1600 = 1599).
local function roll() return armed and 0 or 1599 end

local function controlEncounters()
    emu:setBreakpoint(function()
        if not controlled then return end
        local lr = emu:readRegister("lr") & ~1
        if lr < CFG.wild_start or lr >= CFG.wild_end then return end
        answer(S.gRngValue, 24691, roll())
    end, S.Random)
    -- The rate roll uses sWildEncounterData.rngState, its first word.
    emu:setBreakpoint(function()
        if controlled then answer(S.sWildEncounterData, 12345, roll()) end
    end, S.DoWildEncounterRateDiceRoll)
    local function started()
        battles = battles + 1
        armed = false
        local x, y = position()
        log("battle" .. battles, string.format("pos:%d;%d,ice:%s,flags:%s,temp1:%d,task:%s",
            x, y, ice(), flags(), var(VAR_TEMP_1), stepTask()))
    end
    emu:setBreakpoint(started, S.DoStandardWildBattle)
    emu:setBreakpoint(started, S.StartRoamerBattle)
end

---------------------------------------------------------------------------
-- Movement
---------------------------------------------------------------------------
-- Hold a direction (plus extra buttons) until a step toward (x, y) begins.
-- Nothing is released here unless opts.release is set.
local function walk(key, x, y, opts)
    opts = opts or {}
    emu:setKeys(key | (opts.with or 0))
    local began, last = nil, {position()}
    for _ = 1, 600 do
        coroutine.yield()
        local px, py = position()
        if px ~= last[1] or py ~= last[2] then
            log("step", string.format("%d;%d->%d;%d frame:%d", last[1], last[2], px, py, frame))
            last = {px, py}
        end
        if px == x and py == y then began = true break end
        if locked() == 1 then break end
    end
    check(began, string.format("never reached %d,%d", x, y))
    if opts.arm then armed = true end
    if not opts.keep then emu:setKeys(0) end
end

local function step(key, x, y, opts)
    walk(key, x, y, opts)
    rest()
end

local function awaitingAction()
    return emu:read32(S.gBattlerControllerFuncs) == S.HandleInputChooseAction + 1
end

-- Finish a wild battle from the ordinary menus, keeping `held` down again once
-- the battle is over so that it is still held during the field fade-in.
local function finishBattle(how, held)
    emu:setKeys(0)
    waitFor("battle screen", 900, function() return isCb2("BattleMainCB2") end)
    for _ = 1, 300 do
        if awaitingAction() then break end
        press(B, 20)
    end
    check(awaitingAction(), "no action menu")
    wait(20)
    if how ~= "win" then
        press(RIGHT, 10)
        press(DOWN, 10)
        press(A, 40)
    end
    -- A picks FIGHT and Psychic; B only advances the text after running.
    for _ = 1, 400 do
        if not isCb2("BattleMainCB2") then break end
        press(how == "win" and A or B, 30)
    end
    check(not isCb2("BattleMainCB2"), "battle did not end")
    emu:setKeys(held or 0)
    waitFor("return to field", 1200, function() return isCb2("CB2_Overworld") end)
    log("outcome", emu:read8(S.gBattleOutcome))
end

local function awaitBattle(count)
    waitFor("wild encounter", 600, function() return battles == count end)
end

-- Walk onto a tile with the encounter armed, battle, and come back.
local function encounterStep(key, x, y, opts, how)
    opts = opts or {}
    local before = battles
    walk(key, x, y, {arm = true, with = opts.with, keep = opts.keep})
    awaitBattle(before + 1)
    finishBattle(how or "run")
    rest()
end

-- From a cracked tile's neighbour, walk back on and fall to B1F.
local function fall(key, x, y, opts)
    opts = opts or {}
    check(tile(x, y) == CRACKED, "tile to fall through is not cracked: " .. ice())
    local before = battles
    walk(key, x, y, {with = opts.with, arm = opts.arm, keep = opts.keep})
    waitFor("fall to B1F", 1500, function()
        local group, num = mapNum()
        return group == MAP_GROUP and num == MAP_B1F
    end)
    emu:setKeys(0)
    armed = false
    rest()
    check(battles == before, "an encounter started on the breaking step")
    check(at(x, y), string.format("landed at %d,%d instead of %d,%d", position(), select(2, position()), x, y))
    snapshot("fallen")
end

local function checkCracked(label, coords, x, y)
    snapshot(label)
    check(at(x, y), label .. ": player moved")
    check(locked() == 0, label .. ": controls still locked")
    check(var(VAR_TEMP_1) == 0, label .. ": fall pending")
    for i, c in ipairs(ICE) do
        local wanted = THIN
        for _, w in ipairs(coords) do
            if c[1] == w[1] and c[2] == w[2] then wanted = CRACKED end
        end
        check(tile(c[1], c[2]) == wanted, label .. ": wrong ice state " .. ice())
        check(flag(i) == (wanted == CRACKED and 1 or 0), label .. ": wrong flags " .. flags())
    end
end

---------------------------------------------------------------------------
-- Setup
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
    call("FlagSet", FLAG_SYS_B_DASH)
    call("ZeroPlayerPartyMons")
    call("ScriptGiveMon", MEWTWO, 100) -- always escapes, and wins with Psychic
    call("ScriptSetMonMoveSlot", 0, MOVE_PSYCHIC, 0)
end

local function warp(x, y)
    call("SetWarpDestination", MAP_GROUP, MAP_1F, 0xFFFFFFFF, x, y)
    call("DoWarp")
    wait(240)
    waitFor("warp", 1200, idle)
    wait(30)
    check(at(x, y), "warp did not arrive")
end

local function rideBike()
    check(call("AddBagItem", ITEM_BICYCLE, 1) & 0xFF == 1, "could not add the Bicycle")
    emu:write16(sb1() + 0x296, ITEM_BICYCLE)
    press(SELECT, 90)
    rest()
    check(emu:read8(S.gPlayerAvatar) & 6 ~= 0, "not on the Bicycle")
end

-- START, SAVE, confirm. Buttons only.
local function saveFromMenu()
    press(START, 40)
    check(findTask("Task_StartMenuHandleInput"), "start menu did not open")
    for _ = 1, 3 do press(DOWN, 15) end -- POKeMON, BAG, player, SAVE
    for _ = 1, 30 do
        press(A, 60)
        if idle() then break end
    end
    rest()
    snapshot("saved")
end

---------------------------------------------------------------------------
-- Scenarios. All but the walks between floors stay on 1F.
---------------------------------------------------------------------------
local A1 = {8, 3} -- thin ice with floor at (7,3)

-- Step off to the left neighbour and back to fall.
local function offAndFall(opts)
    opts = opts or {}
    step(LEFT, 7, 3, {with = opts.with})
    snapshot("stepped_off")
    fall(RIGHT, 8, 3, opts)
    step(RIGHT, 9, 3) -- can walk on B1F
    log("moved_on_b1f", "1")
end

local SCENARIOS = {}

SCENARIOS.control = function()
    warp(7, 3)
    snapshot("start")
    step(RIGHT, 8, 3)
    checkCracked("cracked", {A1}, 8, 3)
    offAndFall()
end

local function encounterOnIce(with)
    return function()
        warp(7, 3)
        snapshot("start")
        encounterStep(RIGHT, 8, 3, {with = with})
        checkCracked("returned", {A1}, 8, 3)
        offAndFall({with = with})
    end
end

SCENARIOS["walk-encounter"] = encounterOnIce(0)
SCENARIOS["run-encounter"] = encounterOnIce(B)

SCENARIOS["bike-encounter"] = function()
    warp(7, 3)
    rideBike()
    snapshot("start")
    encounterStep(RIGHT, 8, 3)
    checkCracked("returned", {A1}, 8, 3)
    offAndFall()
end

SCENARIOS["win-encounter"] = function()
    warp(7, 3)
    snapshot("start")
    encounterStep(RIGHT, 8, 3, nil, "win")
    checkCracked("returned", {A1}, 8, 3)
    offAndFall()
end

-- A direction stays held through the step, the transition and the fade back.
SCENARIOS["held-through-battle"] = function()
    warp(8, 5)
    snapshot("start")
    step(UP, 8, 4)
    walk(UP, 8, 3, {arm = true, keep = true})
    awaitBattle(1)
    finishBattle("run", LEFT) -- held before the field is back
    waitFor("first step after the battle", 900, function() return at(7, 3) end)
    emu:setKeys(0)
    rest()
    checkCracked("moved_off", {A1}, 7, 3)
    fall(RIGHT, 8, 3)
    step(RIGHT, 9, 3)
    log("moved_on_b1f", "1")
end

-- The encounter comes on the step after leaving the thin ice.
SCENARIOS["after-ice-encounter"] = function()
    warp(7, 3)
    step(RIGHT, 8, 3)
    encounterStep(LEFT, 7, 3)
    checkCracked("returned", {A1}, 7, 3)
    fall(RIGHT, 8, 3)
    step(RIGHT, 9, 3)
    log("moved_on_b1f", "1")
end

-- Leaving at once: the next step starts while the battle is still pending.
SCENARIOS["before-ice-encounter"] = function()
    warp(6 + 2, 4) -- (8,4), below the thin ice
    step(LEFT, 7, 4)
    encounterStep(UP, 7, 3)
    step(RIGHT, 8, 3)
    checkCracked("cracked", {A1}, 8, 3)
    offAndFall()
end

-- A turn in place on cracked ice can also start an encounter.
SCENARIOS["turn-encounter"] = function()
    warp(7, 3)
    step(RIGHT, 8, 3)
    checkCracked("cracked", {A1}, 8, 3)
    armed = true
    press(UP, 1) -- the wall above: turn or bump, no step
    awaitBattle(1)
    finishBattle("run")
    rest()
    checkCracked("returned", {A1}, 8, 3)
    offAndFall()
end

-- An armed encounter must lose to the fall on the step that breaks the ice.
local function breakArmed(with, bike)
    return function()
        warp(7, 3)
        if bike then rideBike() end
        step(RIGHT, 8, 3, {with = with})
        step(LEFT, 7, 3, {with = with})
        snapshot("stepped_off")
        fall(RIGHT, 8, 3, {with = with, arm = true})
        step(RIGHT, 9, 3)
        log("moved_on_b1f", "1")
    end
end

SCENARIOS["break-armed-walk"] = breakArmed(0)
SCENARIOS["break-armed-run"] = breakArmed(B)
SCENARIOS["break-armed-bike"] = breakArmed(0, true)

-- The breaking step with the direction held: the fall must be from that tile.
SCENARIOS["break-held-bike"] = function()
    warp(7, 9)
    rideBike()
    step(RIGHT, 8, 9)
    step(LEFT, 7, 9)
    fall(RIGHT, 8, 9, {keep = true})
end

-- Two thin tiles in a row without stopping, then an encounter past them.
local function twoInARow(with, bike)
    return function()
        warp(7, 9)
        if bike then rideBike() end
        snapshot("start")
        walk(RIGHT, 8, 9, {with = with, keep = true})
        walk(RIGHT, 9, 9, {with = with, keep = true})
        walk(RIGHT, 10, 9, {with = with, arm = true})
        awaitBattle(1)
        finishBattle("run")
        rest()
        checkCracked("returned", {{8, 9}, {9, 9}}, 10, 9)
        fall(LEFT, 9, 9)
    end
end

SCENARIOS["two-walk"] = twoInARow(0)
SCENARIOS["two-run"] = twoInARow(B)
SCENARIOS["two-bike"] = twoInARow(0, true)

-- START as early as the game accepts it, party screen, and back.
SCENARIOS["menu-after-step"] = function()
    warp(7, 3)
    walk(RIGHT, 8, 3)
    for i = 1, 60 do
        emu:setKeys(i % 2 == 1 and START or 0)
        coroutine.yield()
        if findTask("Task_StartMenuHandleInput") then break end
    end
    emu:setKeys(0)
    check(findTask("Task_StartMenuHandleInput"), "start menu did not open")
    wait(30)
    press(A, 120)
    check(not isCb2("CB2_Overworld"), "party screen did not open")
    for _ = 1, 20 do
        if isCb2("CB2_Overworld") then break end
        press(B, 90)
    end
    wait(90)
    press(B, 30)
    rest()
    checkCracked("returned", {A1}, 8, 3)
    offAndFall()
end

-- "REPEL's effect wore off" on the thin ice step.
SCENARIOS["repel-wore-off"] = function()
    warp(7, 3)
    call("VarSet", VAR_REPEL_STEP_COUNT, 1)
    walk(RIGHT, 8, 3)
    waitFor("repel message", 600, function() return locked() == 1 end)
    wait(120)
    shot("repel-message")
    for _ = 1, 10 do
        if locked() == 0 then break end
        press(A, 40)
    end
    rest()
    check(var(VAR_REPEL_STEP_COUNT) == 0, "Repel did not run out")
    checkCracked("returned", {A1}, 8, 3)
    offAndFall()
end

-- Real warps: down the ladder, back up, and the ice is thin again.
SCENARIOS["exit-reentry"] = function()
    local function awaitMap(num)
        waitFor("ladder", 1500, function() return select(2, mapNum()) == num end)
        emu:setKeys(0)
        wait(60)
        rest()
    end
    warp(14, 5)
    encounterStep(RIGHT, 15, 5)
    checkCracked("returned", {{15, 5}}, 15, 5)
    step(LEFT, 14, 5)
    step(UP, 14, 4)
    step(LEFT, 13, 4)
    step(UP, 13, 3)
    walk(LEFT, 12, 3)
    awaitMap(MAP_B1F)
    snapshot("left")
    step(LEFT, 11, 3)
    walk(RIGHT, 12, 3)
    awaitMap(MAP_1F)
    checkCracked("reentered", {}, 12, 3)
    step(RIGHT, 13, 3)
    step(DOWN, 13, 4)
    step(RIGHT, 14, 4)
    step(DOWN, 14, 5)
    step(RIGHT, 15, 5)
    checkCracked("cracked_again", {{15, 5}}, 15, 5)
    step(LEFT, 14, 5)
    fall(RIGHT, 15, 5)
end

-- Save while standing on the cracked ice after the battle, then continue in a
-- new emulator process. Saving is allowed on any tile the player can stop on.
SCENARIOS["save-reload"] = function()
    if CFG.phase == "first" then
        warp(7, 3)
        encounterStep(RIGHT, 8, 3)
        checkCracked("returned", {A1}, 8, 3)
        saveFromMenu()
    else
        checkCracked("reloaded", {A1}, 8, 3)
        offAndFall()
    end
end

-- The same, saving on the floor beside the cracked ice.
SCENARIOS["save-reload-off"] = function()
    if CFG.phase == "first" then
        warp(7, 3)
        encounterStep(RIGHT, 8, 3)
        step(LEFT, 7, 3)
        checkCracked("returned", {A1}, 7, 3)
        saveFromMenu()
    else
        checkCracked("reloaded", {A1}, 7, 3)
        fall(RIGHT, 8, 3)
        step(RIGHT, 9, 3)
        log("moved_on_b1f", "1")
    end
end

local function loadSave()
    wait(700)
    for _ = 1, 200 do
        if isCb2("CB2_Overworld") then break end
        press(A, 40)
    end
    for _ = 1, 12 do press(B, 60) end -- skip the recap of earlier play
    rest()
end

local main = coroutine.create(function()
    wait(1)
    for i, byte in ipairs(CFG.stub) do emu:write8(STUB + i - 1, byte) end
    controlEncounters()
    if CFG.phase == "first" then newGame() else loadSave() end
    controlled, tracing = true, true
    SCENARIOS[CFG.scenario]()
    log("battles", battles)
    log("completed", 1)
end)

local finished = false
log("started", 1)
callbacks:add("frame", function()
    if finished then return end
    frame = frame + 1
    local ok, err = coroutine.resume(main)
    if ok and coroutine.status(main) ~= "dead" then ok, err = pcall(trace) end
    if not ok then
        log("error", err)
        pcall(snapshot, "error_state")
        pcall(shot, "error")
    end
    if not ok or coroutine.status(main) == "dead" then
        finished = true
        emu:setKeys(0)
        log("done", 1)
    end
end)
