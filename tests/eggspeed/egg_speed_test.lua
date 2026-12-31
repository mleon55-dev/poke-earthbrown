-- Flame Body / Magma Armor hatching, autorun inside mGBA 0.11. run.py prepends a
-- CFG table. The field, save and trampoline helpers follow
-- tests/dojohint/dojo_hint_test.lua; run.py's docstring says which parts are
-- button input and which are fixtures.

local MAILBOX, STUB, SCRATCH = 0x0203FD80, 0x0203FD00, 0x0203FE00 -- unused top of EWRAM
local A, B, START, RIGHT, LEFT, UP, DOWN = 1, 2, 8, 16, 32, 64, 128
local S, C, O = CFG.sym, CFG.const, CFG.opts

local STARTMENU_SAVE, QL_STATE_PLAYBACK = 4, 2
local MON = 100
-- SaveBlock1.daycare.stepCounter; a hatch cycle is the step that makes it 255
local STEP_COUNTER = 0x2F80 + 0x11A

local out = assert(io.open(CFG.log, "w"))
local function log(key, value)
    out:write(key, "=", tostring(value), "\n")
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

local function sb1() return emu:read32(S.gSaveBlock1Ptr) end
local function pos() return emu:read16(sb1()), emu:read16(sb1() + 2) end

local checks = 0
local function check(ok, message)
    checks = checks + 1
    if not ok then
        emu:screenshot(CFG.dir .. "/failed.png")
        error(message)
    end
end

local function same(got, wanted, what)
    check(got == wanted, string.format("%s is %s, wanted %s", what, tostring(got), tostring(wanted)))
end

local function waitFor(what, limit, predicate)
    for _ = 1, limit do
        if predicate() then return end
        coroutine.yield()
    end
    check(false, string.format("timed out waiting for %s (callback2=%08x)", what, cb2()))
end

local function call(name, ...)
    local args = {...}
    for i, byte in ipairs(CFG.stub) do emu:write8(STUB + i - 1, byte) end
    emu:write32(MAILBOX, S[name] + 1)
    for i = 1, 8 do emu:write32(MAILBOX + 4 * i, args[i] or 0) end
    emu:write32(MAILBOX + 36, emu:read32(S.gMain)) -- callback1 to restore
    emu:write32(MAILBOX + 44, 0)
    emu:write32(S.gMain, STUB + 1)
    waitFor(name, 600, function() return emu:read32(MAILBOX + 44) == 1 end)
    return emu:read32(MAILBOX + 40)
end

---------------------------------------------------------------------------
-- Field helpers
---------------------------------------------------------------------------
local continued, hatchScenes = false, 0

local function watch()
    emu:setBreakpoint(function() continued = true end, S.CB2_ContinueSavedGame)
    emu:setBreakpoint(function() continued = true end, S.CB2_EnterFieldFromQuestLog)
    emu:setBreakpoint(function() hatchScenes = hatchScenes + 1 end, S.EggHatch)
end

local function idle()
    return isCb2("CB2_Overworld") and emu:read8(S.sLockFieldControls) == 0
        and emu:read8(S.gQuestLogState) < QL_STATE_PLAYBACK
end

local function settle()
    local calm = 0
    waitFor("field idle", 3000, function()
        calm = idle() and calm + 1 or 0
        return calm >= 40
    end)
end

local function toOverworld()
    waitFor("overworld", 3000, function() return isCb2("CB2_Overworld") end)
    wait(180)
end

local function newGame()
    wait(700)
    for i = 1, 1500 do
        if isCb2("CB2_Overworld") then break end
        press(i % 6 == 0 and START or A, 20)
    end
    toOverworld()
    settle()
end

local function continueGame()
    wait(700)
    same(emu:read16(S.gSaveFileStatus), 1, "save load status")
    for _ = 1, 1500 do
        if continued then break end
        press(A, 40)
    end
    check(continued, "Continue never ran")
    for _ = 1, 12 do press(B, 60) end
    toOverworld()
    for _ = 1, 60 do
        wait(40)
        if idle() then break end
        press(B, 40)
    end
    settle()
end

-- Hold one direction until the player changes tile; false if something blocks.
local function move(key)
    local x, y = pos()
    emu:setKeys(key)
    local moved = false
    for _ = 1, 40 do
        coroutine.yield()
        local nx, ny = pos()
        if nx ~= x or ny ~= y then moved = true break end
    end
    emu:setKeys(0)
    wait(18)
    return moved
end

-- One real step, pacing between two tiles of the starting room.
local heading = LEFT
local function step()
    local other = heading == LEFT and RIGHT or LEFT
    if move(other) then
        heading = other
    else
        check(move(heading), "could not pace")
    end
end

local function save()
    local counter = emu:read32(S.gSaveCounter)
    press(START, 40)
    local found = false
    for _ = 1, 10 do
        if emu:read8(S.sStartMenuOrder + emu:read8(S.sStartMenuCursorPos)) == STARTMENU_SAVE then
            found = true
            break
        end
        press(DOWN, 15)
    end
    check(found, "SAVE not in the Start menu")
    press(A, 60)
    for _ = 1, 120 do
        if emu:read32(S.gSaveCounter) ~= counter and idle() then break end
        press(A, 40)
    end
    check(emu:read32(S.gSaveCounter) ~= counter, "the game did not save")
    wait(120)
end

---------------------------------------------------------------------------
-- Party and hatch counters
---------------------------------------------------------------------------
local function mon(i) return S.gPlayerParty + MON * i end
local function partyCount() return emu:read8(S.gPlayerPartyCount) end
local function get(i, field) return call("GetMonData3", mon(i), C[field], 0) end

local function set(i, field, value)
    emu:write32(SCRATCH, value)
    call("SetMonData", mon(i), C[field], SCRATCH)
end

local function stepCounter() return emu:read8(sb1() + STEP_COUNTER) end

-- The hatch counters of party slots 2 onward that began as eggs, "-" once hatched.
local function counters(slots)
    local list = {}
    for _, i in ipairs(slots) do
        list[#list + 1] = get(i, "MON_DATA_IS_EGG") == 1 and tostring(get(i, "MON_DATA_FRIENDSHIP")) or "-"
    end
    return table.concat(list, " ")
end

local ABILITY = {
    MEWTWO = "ABILITY_PRESSURE", MAGMAR = "ABILITY_FLAME_BODY", CAMERUPT = "ABILITY_MAGMA_ARMOR",
}

-- members: {"MAGMAR"}, {"MAGMAR", fainted = true} or {"TOGEPI", cycles = 10} for an egg
local function build(members)
    same(partyCount(), 0, "party size before setup")
    for i, m in ipairs(members) do
        local slot = i - 1
        if m.cycles then
            call("ScriptGiveEgg", C["SPECIES_" .. m[1]])
            set(slot, "MON_DATA_FRIENDSHIP", m.cycles)
            same(get(slot, "MON_DATA_IS_EGG"), 1, m[1] .. " is an egg")
            same(get(slot, "MON_DATA_FRIENDSHIP"), m.cycles, m[1] .. " hatch counter")
        else
            call("ScriptGiveMon", C["SPECIES_" .. m[1]], 30)
            same(call("GetMonAbility", mon(slot)), C[ABILITY[m[1]]], m[1] .. " ability")
            if m.fainted then
                set(slot, "MON_DATA_HP", 0)
                same(get(slot, "MON_DATA_HP"), 0, "fainted HP")
            end
        end
    end
    same(partyCount(), #members, "party size")
end

local function eggSlots(members)
    local slots = {}
    for i, m in ipairs(members) do
        if m.cycles then slots[#slots + 1] = i - 1 end
    end
    return slots
end

-- Finish the hatch scene a step started; B reads on and declines the nickname.
local function finishHatch(slot, species)
    for _ = 1, 400 do
        if idle() and get(slot, "MON_DATA_IS_EGG") == 0 then break end
        press(B, 30)
    end
    settle()
    same(get(slot, "MON_DATA_IS_EGG"), 0, "hatched egg flag")
    same(get(slot, "MON_DATA_SPECIES"), C["SPECIES_" .. species], "hatched species")
    same(emu:read16(S.gSpecialVar_0x8004), slot, "hatched slot")
end

-- The last step of an interval, then the counters it must leave and the egg,
-- if any, whose scene it must run to the end.
local function boundary(members, slots, wanted)
    local scenes = hatchScenes
    step()
    wait(20)
    same(stepCounter(), 255, "step counter at the boundary")
    if wanted.hatch then
        finishHatch(wanted.hatch, members[wanted.hatch + 1][1])
        same(hatchScenes, scenes + 1, "hatch scenes")
    else
        settle()
        same(hatchScenes, scenes, "hatch scenes")
    end
    local got = counters(slots)
    same(got, wanted[1], "hatch counters")
    log("cycle", got .. (wanted.hatch and (" (hatched slot " .. wanted.hatch .. ")") or ""))
end

-- A boundary with the step counter placed one short of it.
local function cycle(members, slots, wanted)
    emu:write8(sb1() + STEP_COUNTER, 254)
    boundary(members, slots, wanted)
end

---------------------------------------------------------------------------
-- Cases
---------------------------------------------------------------------------
local function egg(species, cycles) return {species, cycles = cycles} end
local MEW, FLAME, MAGMA = {"MEWTWO"}, {"MAGMAR"}, {"CAMERUPT"}

local function single(members, faster, plain)
    return {members = members, bonus = {{faster}}, stock = {{plain}}}
end

local CASES = {
    none = single({MEW, egg("TOGEPI", 10)}, "9", "9"),
    flame = single({FLAME, egg("TOGEPI", 10)}, "8", "9"),
    magma = single({MAGMA, egg("TOGEPI", 10)}, "8", "9"),
    nonlead = single({MEW, FLAME, egg("TOGEPI", 10)}, "8", "9"),
    fainted = single({MEW, {"MAGMAR", fainted = true}, egg("TOGEPI", 10)}, "8", "9"),
    both = single({MEW, FLAME, MAGMA, egg("TOGEPI", 10)}, "8", "9"),
    -- Slugma's Abilities do not count while it is still an egg.
    eggholder = single({MEW, egg("SLUGMA", 10), egg("TOGEPI", 10)}, "9 9", "9 9"),
    lastcycle = {
        members = {FLAME, egg("TOGEPI", 1)},
        bonus = {{"0"}, {"-", hatch = 1}},
        stock = {{"0"}, {"-", hatch = 1}},
    },
    odd = {
        members = {FLAME, egg("TOGEPI", 3)},
        bonus = {{"1"}, {"0"}, {"-", hatch = 1}},
        stock = {{"2"}, {"1"}, {"0"}, {"-", hatch = 1}},
    },
    multi = {
        members = {MEW, FLAME, egg("TOGEPI", 5), egg("PICHU", 1), egg("CLEFFA", 2)},
        bonus = {{"3 0 0"}, {"1 - 0", hatch = 3}, {"0 - -", hatch = 4}, {"- - -", hatch = 2}},
        stock = {{"4 0 1"}, {"3 - 1", hatch = 3}, {"2 - 0"}, {"1 - -", hatch = 4},
                 {"0 - -"}, {"- - -", hatch = 2}},
    },
}

local PHASES = {}

function PHASES.case()
    local case = CASES[O.case]
    newGame()
    build(case.members)
    local slots = eggSlots(case.members)
    for _, wanted in ipairs(case[O.expect]) do
        cycle(case.members, slots, wanted)
    end
end

-- Nothing but walking from the new game's zeroed step counter, over two intervals.
function PHASES.interval()
    local members = {FLAME, egg("TOGEPI", 10)}
    newGame()
    build(members)
    same(stepCounter(), 0, "step counter of a new game")
    for _, round in ipairs({
        {steps = 254, held = "10", after = O.expect == "bonus" and "8" or "9"},
        {steps = 255, held = O.expect == "bonus" and "8" or "9", after = O.expect == "bonus" and "6" or "8"},
    }) do
        for _ = 1, round.steps do step() end
        same(stepCounter(), 254, "step counter one short")
        same(counters({1}), round.held, "counter before the boundary")
        boundary(members, {1}, {round.after})
    end
end

local SAVED = {MEW, FLAME, egg("TOGEPI", 6), egg("PICHU", 3)}
local SAVED_SLOTS = {2, 3}
-- Counters after the first boundary, by the build that makes the save.
local AT_SAVE = {bonus = "4 1", stock = "5 2"}
local SAVED_STEPS = 245

function PHASES.save()
    newGame()
    build(SAVED)
    cycle(SAVED, SAVED_SLOTS, {AT_SAVE[O.expect]})
    emu:write8(sb1() + STEP_COUNTER, 240)
    for _ = 1, SAVED_STEPS - 240 do step() end
    same(stepCounter(), SAVED_STEPS, "step counter before saving")
    save()
end

-- O.from: which build wrote the save being continued.
function PHASES.resume()
    local after = {
        bonus = {
            bonus = {{"2 0"}, {"0 -", hatch = 3}},
            stock = {{"3 0"}, {"1 -", hatch = 3}},
        },
        stock = {
            stock = {{"4 1"}, {"3 0"}, {"2 -", hatch = 3}},
        },
    }
    local wanted = after[O.expect][O.from]
    continueGame()
    same(partyCount(), 4, "party size after Continue")
    same(call("GetMonAbility", mon(1)), C.ABILITY_FLAME_BODY, "holder after Continue")
    same(counters(SAVED_SLOTS), AT_SAVE[O.from], "counters after Continue")
    same(stepCounter(), SAVED_STEPS, "step counter after Continue")
    for _ = 1, 254 - SAVED_STEPS do step() end
    same(counters(SAVED_SLOTS), AT_SAVE[O.from], "counters one step short")
    boundary(SAVED, SAVED_SLOTS, wanted[1])
    for i = 2, #wanted do cycle(SAVED, SAVED_SLOTS, wanted[i]) end
end

local main = coroutine.create(function()
    wait(1)
    watch()
    PHASES[CFG.phase]()
end)

local finished = false
log("started", 1)
callbacks:add("frame", function()
    if finished then return end
    local ok, err = coroutine.resume(main)
    if not ok then log("error", err) end
    if not ok or coroutine.status(main) == "dead" then
        finished = true
        log("checks", checks)
        log("done", 1)
    end
end)
