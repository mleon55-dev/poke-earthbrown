-- Roaming-beast outcome test, autorun inside mGBA 0.11. run.py prepends a CFG
-- table (scenario, phase, symbol addresses, stub bytes) before each launch.
-- Test state is created by calling the game's own functions.

local MAILBOX, STUB = 0x0203FC00, 0x0203FD00 -- unused top of EWRAM
local ROAMER_OFFSET = 0x30D0
local A, B, RIGHT, LEFT, UP, DOWN = 1, 2, 16, 32, 64, 128
local SNORLAX, MEWTWO, WOBBUFFET = 143, 150, 202
local SPLASH, PSYCHIC, MASTER_BALL = 150, 94, 1
local S = CFG.sym
local PARTY_MON_SIZE = 100
local MON_DATA_COOL, MON_DATA_BEAUTY, MON_DATA_CUTE, MON_DATA_STATUS = 22, 23, 24, 55
-- Paralysis, then three different contest values; keep in step with run.py.
local SEED_STATUS, SEED_COOL, SEED_BEAUTY, SEED_CUTE = 0x40, 0x11, 0x22, 0x33
local MON_DATA_HP_IV = 39 -- HP, Atk, Def, Speed, SpAtk, SpDef are consecutive
-- HP 13, Atk 26, Def 19, Speed 7, SpAtk 23, SpDef 30
local SEED_IVS = 13 | (26 << 5) | (19 << 10) | (7 << 15) | (23 << 20) | (30 << 25)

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
    wait(after or 12)
end

local function cb2() return emu:read32(S.gMain + 4) end
local function isCb2(name) return cb2() == S[name] + 1 end
local function inBattle() return (emu:read8(S.gMain + 0x439) & 2) ~= 0 end

local function waitFor(what, limit, predicate)
    for _ = 1, limit do
        if predicate() then return end
        coroutine.yield()
    end
    error(string.format("timed out waiting for %s (callback2=%08x)", what, cb2()))
end

local function setMainCallback(name)
    emu:write32(S.gMain, 0)
    emu:write32(S.gMain + 4, S[name] + 1)
    emu:write8(S.gMain + 0x438, 0)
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

local function logRoamer(prefix)
    local r = emu:read32(S.gSaveBlock1Ptr) + ROAMER_OFFSET
    log(prefix .. "_ivs", emu:read32(r))
    log(prefix .. "_personality", emu:read32(r + 4))
    log(prefix .. "_species", emu:read16(r + 8))
    log(prefix .. "_hp", emu:read16(r + 10))
    log(prefix .. "_level", emu:read8(r + 12))
    log(prefix .. "_status", emu:read8(r + 13))
    log(prefix .. "_cool", emu:read8(r + 14))
    log(prefix .. "_beauty", emu:read8(r + 15))
    log(prefix .. "_cute", emu:read8(r + 16))
    log(prefix .. "_active", emu:read8(r + 19))
end

-- Read all six IVs with the game's own getter.
local function logIvs(prefix, mon)
    local ivs = {}
    for stat = 0, 5 do
        ivs[#ivs + 1] = call("GetMonData3", mon, MON_DATA_HP_IV + stat, 0)
    end
    log(prefix, table.concat(ivs, ","))
end

-- Read the status word and contest values through their own fields.
local function logCondition(prefix, mon)
    local function get(field) return call("GetMonData3", mon, field, 0) & 0xFFFFFFFF end
    log(prefix .. "_status", get(MON_DATA_STATUS))
    log(prefix .. "_contest", table.concat({get(MON_DATA_COOL), get(MON_DATA_BEAUTY), get(MON_DATA_CUTE)}, ","))
end

-- Stand on the roamer's map and roll until the game builds the encounter
-- Pokemon from the saved record. Returns false if it never appears.
local function meet()
    local block = emu:read32(S.gSaveBlock1Ptr)
    local original = emu:read16(block + 4)
    emu:write16(block + 4, emu:read16(S.sRoamerLocation))
    local met = false
    for _ = 1, 60 do
        if (call("TryStartRoamerEncounter") & 0xFF) == 1 then
            met = true
            break
        end
    end
    emu:write16(block + 4, original)
    return met
end

local function toOverworld()
    waitFor("overworld", 3000, function() return isCb2("CB2_Overworld") end)
    wait(180)
end

local function battleInput(scenario, state)
    if scenario == "playerrun" or scenario == "status" then
        -- B advances text. Press A only once the cursor really is on RUN, so a
        -- menu that appears mid-sequence cannot select FIGHT instead.
        press(B); press(DOWN); press(RIGHT)
        if emu:read8(S.gActionSelectionCursor) == 3 then press(A, 30) end
    elseif scenario == "capture" and not state.threw then
        press(B); press(UP); press(LEFT); press(RIGHT); press(A, 150)
        if inBattle() and not isCb2("BattleMainCB2") then -- the Bag is open
            press(RIGHT, 40); press(RIGHT, 40); press(A, 40); press(A, 120)
            state.threw = true
        end
    elseif scenario == "capture" then
        press(B, 20) -- also declines the nickname prompt
    else
        press(A, 20)
    end
end

local function fight(scenario)
    call("StartRoamerBattle")
    waitFor("battle", 2000, function() return isCb2("BattleMainCB2") end)

    local trapId
    if scenario == "capture" or scenario == "defeat" then -- keep the roamer: Mean Look flag
        trapId = callbacks:add("frame", function()
            local mon = S.gBattleMons + 0x58
            if inBattle() and emu:read16(mon) ~= 0 then
                emu:write32(mon + 0x50, emu:read32(mon + 0x50) | (1 << 26))
            end
        end)
    end

    -- The roamer picks moves at random, so keep the player's mon alive until
    -- it chooses Roar.
    local healId
    if scenario == "roar" then
        healId = callbacks:add("frame", function()
            local mon = S.gBattleMons
            if inBattle() and emu:read16(mon + 0x28) ~= 0 then
                emu:write16(mon + 0x28, emu:read16(mon + 0x2C))
            end
        end)
    end

    local state, tries = {}, 0
    while not (isCb2("CB2_Overworld") and not inBattle()) do
        battleInput(scenario, state)
        tries = tries + 1
        if tries > 600 then error("battle did not finish") end
    end
    if trapId then callbacks:remove(trapId) end
    if healId then callbacks:remove(healId) end
    wait(180)
end

local function phaseBattle()
    local scenario = CFG.scenario
    -- With no save file, play through the title screen and opening speech. A
    -- advances text and accepts choices; Start jumps to OK on the naming screen.
    wait(700)
    for i = 1, 1500 do
        if isCb2("CB2_Overworld") then break end
        press(i % 6 == 0 and 8 or A, 20)
    end
    toOverworld()

    local species, level, move = SNORLAX, 50, SPLASH
    if scenario == "roar" then species = WOBBUFFET end -- Shadow Tag stops the roamer fleeing
    if scenario == "defeat" then species, level, move = MEWTWO, 100, PSYCHIC end
    if scenario == "playerrun" or scenario == "status" then species, level = MEWTWO, 100 end -- fast enough to always escape
    call("ZeroPlayerPartyMons")
    call("ScriptGiveMon", species, level)
    call("SetMonMoveSlot", S.gPlayerParty, move, 0)
    call("InitRoamer")
    -- Seed the saved record, then fight the Pokemon the game rebuilds from it.
    emu:write32(emu:read32(S.gSaveBlock1Ptr) + ROAMER_OFFSET, SEED_IVS)
    if scenario == "status" then
        local r = emu:read32(S.gSaveBlock1Ptr) + ROAMER_OFFSET
        for i, value in ipairs({SEED_STATUS, SEED_COOL, SEED_BEAUTY, SEED_CUTE}) do
            emu:write8(r + 12 + i, value)
        end
    end
    if scenario == "capture" then call("AddBagItem", MASTER_BALL, 1) end
    logRoamer("before")
    if not meet() then error("roamer was never encountered") end
    -- Read before any battle code can touch the new encounter.
    if scenario == "status" then logCondition("encounter", S.gEnemyParty) end
    logIvs("encounter_ivs", S.gEnemyParty)

    fight(scenario)

    log("outcome", emu:read8(S.gBattleOutcome))
    logRoamer("after")
    if scenario == "capture" then logIvs("caught_ivs", S.gPlayerParty + PARTY_MON_SIZE) end
    log("save_result", call("TrySavingData", 0) & 0xFF)
    wait(120)
end

local function phaseReload()
    wait(700)
    log("load_status", emu:read16(S.gSaveFileStatus))
    setMainCallback("CB2_ContinueSavedGame")
    toOverworld()
    logRoamer("reload")

    -- Can the roamer be met again?
    call("RoamerMoveToOtherLocationSet")
    local met = meet()
    log("met_again", met and 1 or 0)
    if not met then return end
    if CFG.scenario == "status" then logCondition("reencounter", S.gEnemyParty) end
    logIvs("reencounter_ivs", S.gEnemyParty)

    -- After a Roar, go on to catch the re-encountered roamer. The party's
    -- Shadow Tag Wobbuffet keeps it from fleeing first.
    if CFG.scenario == "roar" then
        call("AddBagItem", MASTER_BALL, 1)
        fight("capture")
        log("recapture_outcome", emu:read8(S.gBattleOutcome))
        logIvs("recaptured_ivs", S.gPlayerParty + PARTY_MON_SIZE)
    end
end

local main = coroutine.create(function()
    wait(1)
    for i, byte in ipairs(CFG.stub) do emu:write8(STUB + i - 1, byte) end
    if CFG.phase == "battle" then phaseBattle() else phaseReload() end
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
