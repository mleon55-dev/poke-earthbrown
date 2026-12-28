-- Wild encounter merge test, autorun inside mGBA 0.11. run.py prepends a CFG
-- table (symbols, stub bytes, maps to visit, log and shot folder).
--
-- Encounters come from walking in grass with button input, so they go through
-- the game's own step handling, land table lookup and battle setup. The one
-- thing controlled is the 0-99 land slot roll, replaced right after Random()
-- returns it. Game functions are called to build the starting state (party and
-- warp), and trainer flags are written so no trainer interrupts.

local MAILBOX, STUB = 0x0203FC00, 0x0203FD00 -- unused top of EWRAM
local A, B, START, RIGHT, LEFT, DOWN = 1, 2, 8, 16, 32, 128
local S = CFG.sym

local MEWTWO, MOVE_PSYCHIC = 150, 94
local QL_STATE_PLAYBACK = 2
-- SaveBlock1.flags, and the bytes of it that hold trainer flags 0x500-0x7FF.
local FLAGS_OFFSET, TRAINER_FLAG_FIRST, TRAINER_FLAG_BYTES = 0x0EE0, 0x500 // 8, 0x300 // 8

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
local function inBattle() return (emu:read8(S.gMain + 0x439) & 2) ~= 0 end

local function sb1() return emu:read32(S.gSaveBlock1Ptr) end
local function s16(address)
    local v = emu:read16(address)
    return v >= 0x8000 and v - 0x10000 or v
end
local function pos() return s16(sb1()), s16(sb1() + 2) end
local function map() return emu:read8(sb1() + 4) + 256 * emu:read8(sb1() + 5) end
local function at() local x, y = pos() return string.format("%d,%d", x, y) end

local function check(ok, message)
    if not ok then
        emu:screenshot(CFG.dir .. "/failed.png")
        error(message .. " (player " .. at() .. " map " .. map() .. ")")
    end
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
-- The controlled slot roll
---------------------------------------------------------------------------
local forced, rolls = nil, 0

local function watchRolls()
    emu:setBreakpoint(function()
        rolls = rolls + 1
        if forced then emu:writeRegister("r0", forced) end
    end, CFG.rollAddress)
end

-- How many of the 100 possible rolls pick each slot, asked of the ROM itself.
local function measureWeights()
    local counts = {}
    for slot = 0, 11 do counts[slot + 1] = 0 end
    for roll = 0, 99 do
        forced = roll
        local slot = call("ChooseWildMonIndex_Land") & 0xFF
        counts[slot + 1] = counts[slot + 1] + 1
    end
    forced = nil
    log("weights", table.concat(counts, ","))
end

---------------------------------------------------------------------------
-- Field
---------------------------------------------------------------------------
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

local function newGame()
    wait(700)
    for i = 1, 1500 do
        if isCb2("CB2_Overworld") then break end
        press(i % 6 == 0 and START or A, 20)
    end
    waitFor("overworld", 3000, function() return isCb2("CB2_Overworld") end)
    wait(180)
    settle()
end

local function warpTo(destination, x, y)
    call("SetWarpDestination", destination % 256, destination // 256, 0xFFFFFFFF, x, y)
    call("DoWarp")
    wait(60)
    waitFor("warp", 1200, function() return map() == destination end)
    wait(120)
    settle()
end

local function defeatTrainers()
    for i = 0, TRAINER_FLAG_BYTES - 1 do
        emu:write8(sb1() + FLAGS_OFFSET + TRAINER_FLAG_FIRST + i, 0xFF)
    end
end

---------------------------------------------------------------------------
-- Encounters
---------------------------------------------------------------------------
-- Walk back and forth on a clear stretch of one grass row until a battle
-- starts, then return the wild Pokemon's species and level.
local function meet(roll, left, right)
    forced = roll
    local before = rolls
    emu:write16(S.gBattleMons + 0x58, 0)
    local key = RIGHT
    local started = false
    for _ = 1, 3000 do
        if inBattle() or not isCb2("CB2_Overworld") then started = true break end
        if idle() then
            local x = pos()
            if x <= left then key = RIGHT elseif x >= right then key = LEFT end
            emu:setKeys(key)
            wait(16)
            emu:setKeys(0)
        end
        wait(2)
    end
    check(started, "no wild encounter")
    waitFor("wild battle", 3000, function()
        return inBattle() and isCb2("BattleMainCB2") and emu:read16(S.gBattleMons + 0x58) ~= 0
    end)
    forced = nil
    check(rolls > before, "the battle did not come from a land slot roll")
    return emu:read16(S.gBattleMons + 0x58), emu:read8(S.gBattleMons + 0x58 + 0x2A)
end

local function runAway()
    for _ = 1, 200 do
        if isCb2("CB2_Overworld") and not inBattle() then break end
        -- B advances text. Press A only once the cursor really is on RUN.
        press(B); press(DOWN); press(RIGHT)
        if emu:read8(S.gActionSelectionCursor) == 3 then press(A, 30) end
    end
    check(isCb2("CB2_Overworld") and not inBattle(), "could not run")
    wait(120)
    settle()
end

local function run()
    newGame()
    call("ZeroPlayerPartyMons")
    call("ScriptGiveMon", MEWTWO, 100)
    call("SetMonMoveSlot", S.gPlayerParty, MOVE_PSYCHIC, 0)
    defeatTrainers()
    measureWeights()
    for _, m in ipairs(CFG.maps) do
        warpTo(m.id, m.x, m.y)
        check(map() == m.id, "not on " .. m.name)
        for slot, roll in ipairs(CFG.slotRolls) do
            local species, level = meet(roll, m.left, m.right)
            check(map() == m.id and select(2, pos()) == m.y, "left the grass row on " .. m.name)
            log(m.name .. "_" .. (slot - 1), species .. ":" .. level)
            if slot - 1 == m.shot then
                wait(600) -- past the battle transition, so the wild Pokemon is on screen
                emu:screenshot(CFG.dir .. "/" .. m.name .. ".png")
            end
            runAway()
        end
    end
end

local main = coroutine.create(function()
    wait(1)
    watchRolls()
    run()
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
