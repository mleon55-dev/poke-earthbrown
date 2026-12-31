-- Wild encounter merge test, autorun inside mGBA 0.11. run.py prepends a CFG
-- table (symbols, stub bytes, maps or walks for this job, log and shot folder).
--
-- Encounters come from walking in grass or on cave floor, surfing or casting a
-- rod with button input, so they go through the game's own step or item
-- handling, table lookup and battle setup. The things controlled are the 0-99
-- slot roll and, for Surf and fishing, the level roll, each replaced right after
-- Random() returns it. Game functions are called to build the starting state
-- (party, Bag, warp, Safari mode), and flags, variables and the registered item
-- are written so that no trainer interrupts and a walk has what it needs.

local MAILBOX, STUB = 0x0203FD80, 0x0203FD00 -- unused top of EWRAM
local A, B, SELECT, START, RIGHT, LEFT, UP, DOWN = 1, 2, 4, 8, 16, 32, 64, 128
local KEYS = {U = UP, D = DOWN, L = LEFT, R = RIGHT}
local S = CFG.sym

local MEWTWO, MOVE_PSYCHIC, MOVE_CUT, MOVE_SURF, MOVE_STRENGTH = 150, 94, 15, 57, 70
local QL_STATE_PLAYBACK = 2
local BATTLE_TYPE_SAFARI = 0x80
-- SaveBlock1.flags and .vars, and the flags this test writes.
local FLAGS_OFFSET, VARS_OFFSET = 0x0EE0, 0x1000
local TRAINER_FLAG_FIRST, TRAINER_FLAG_BYTES = 0x500 // 8, 0x300 // 8
local FLAG_BADGE01_GET = 0x820
local VAR_REPEL_STEP_COUNT = 0x4020
local REGISTERED_ITEM_OFFSET = 0x0296 -- SaveBlock1.registeredItem
local PLAYER_SURFING = 0x08 -- PLAYER_AVATAR_FLAG_SURFING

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

local function setFlag(flag, on)
    local address, bit = sb1() + FLAGS_OFFSET + flag // 8, 1 << (flag % 8)
    local byte = emu:read8(address)
    emu:write8(address, on and (byte | bit) or (byte & ~bit))
end

local function varAddress(var) return sb1() + VARS_OFFSET + 2 * (var - 0x4000) end

local function setRepel(steps)
    emu:write16(varAddress(VAR_REPEL_STEP_COUNT), steps)
end

---------------------------------------------------------------------------
-- The controlled slot roll
---------------------------------------------------------------------------
local forced, rolls = nil, 0
local forcedBy, rolled = {}, {water = 0, fishing = 0, level = 0}

local function watchRolls()
    emu:setBreakpoint(function()
        rolls = rolls + 1
        if forced then emu:writeRegister("r0", forced) end
    end, CFG.rollAddress)
    for site, address in pairs(CFG.rollAddresses) do
        emu:setBreakpoint(function()
            rolled[site] = rolled[site] + 1
            if forcedBy[site] then emu:writeRegister("r0", forcedBy[site]) end
        end, address)
    end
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

    counts = {0, 0, 0, 0, 0}
    for roll = 0, 99 do
        forcedBy.water = roll
        local slot = call("ChooseWildMonIndex_WaterRock") & 0xFF
        counts[slot + 1] = counts[slot + 1] + 1
    end
    forcedBy.water = nil
    log("weights_water", table.concat(counts, ","))

    counts = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
    for rod = 0, 2 do
        for roll = 0, 99 do
            forcedBy.fishing = roll
            local slot = call("ChooseWildMonIndex_Fishing", rod) & 0xFF
            counts[slot + 1] = counts[slot + 1] + 1
        end
    end
    forcedBy.fishing = nil
    log("weights_fishing", table.concat(counts, ","))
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

-- Warp number -1 places the player at x, y (signed bytes); otherwise at the warp.
local function warpTo(destination, x, y, warp)
    if warp and warp >= 0 then x, y = -1, -1 else warp = -1 end
    assert(x < 128 and y < 128, "coordinate too large for a warp")
    call("SetWarpDestination", destination % 256, destination // 256, warp & 0xFFFFFFFF, x & 0xFFFFFFFF,
        y & 0xFFFFFFFF)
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
-- Walk back and forth on a clear stretch of one row until a battle starts, then
-- return the wild Pokemon's species, level and whether it is a Safari battle.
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
    local safari = (emu:read32(S.gBattleTypeFlags) & BATTLE_TYPE_SAFARI) ~= 0
    return emu:read16(S.gBattleMons + 0x58), emu:read8(S.gBattleMons + 0x58 + 0x2A), safari
end

local function runAway()
    for _ = 1, 200 do
        if isCb2("CB2_Overworld") and not inBattle() then break end
        -- B advances text. Press A only once the cursor really is on RUN, which
        -- is position 3 in both the ordinary and the Safari battle menu.
        press(B); press(DOWN); press(RIGHT)
        if emu:read8(S.gActionSelectionCursor) == 3 then press(A, 30) end
    end
    check(isCb2("CB2_Overworld") and not inBattle(), "could not run")
    wait(120)
    settle()
end

local function record(key, m, roll, safariZone)
    if safariZone then call("EnterSafariMode") end -- fresh balls and step counter
    local species, level, safari = meet(roll, m.left, m.right)
    check(map() == m.id and select(2, pos()) == m.y, "left the row on " .. m.name)
    log(key, species .. ":" .. level .. ":" .. (safari and 1 or 0))
end

---------------------------------------------------------------------------
-- Walking a path from an entrance
---------------------------------------------------------------------------
-- Let a message or a scripted step finish.
local function closeScripts()
    local calm = 0
    for i = 1, 2400 do
        calm = idle() and calm + 1 or 0
        if calm >= 3 then return end
        if i % 30 == 0 and calm == 0 and not inBattle() then press(B, 0) else wait(1) end
    end
    check(false, "a script did not finish on the walk")
end

local function keyToward(planned, x, y)
    local cx, cy = pos()
    if cx == x and cy ~= y then return y > cy and DOWN or UP end
    if cy == y and cx ~= x then return x > cx and RIGHT or LEFT end
    return KEYS[planned]
end

-- One tile (or one ledge) to (x, y). False if the game will not let us there.
local function stepTo(planned, x, y)
    local here = map()
    for _ = 1, 8 do
        local cx, cy = pos()
        if map() ~= here or (cx == x and cy == y) then return true end
        emu:setKeys(keyToward(planned, x, y))
        for _ = 1, 40 do
            wait(1)
            local nx, ny = pos()
            if nx ~= cx or ny ~= cy or not idle() then break end
        end
        emu:setKeys(0)
        wait(24)
        closeScripts()
    end
    local cx, cy = pos()
    return cx == x and cy == y
end

-- Face a solid tile (tree, boulder, water, statue) and confirm the prompts.
local function interact(key, done)
    emu:setKeys(KEYS[key])
    wait(10)
    emu:setKeys(0)
    wait(30)
    local locked = false
    for _ = 1, 80 do
        press(A, 30)
        if not idle() then
            locked = true
        elseif locked and (not done or done()) then
            wait(30)
            return
        end
    end
    check(false, "the interaction did not finish")
end

-- Hold a direction until a warp or a fall moves the player.
local function warpBy(key, destination, from, x, y)
    local function moved()
        local cx, cy = pos()
        return map() == destination and (map() ~= from or math.abs(cx - x) + math.abs(cy - y) > 2)
    end
    for _ = 1, 4 do
        if moved() then break end
        emu:setKeys(KEYS[key])
        for _ = 1, 60 do
            wait(1)
            if map() ~= from or not idle() then break end
        end
        emu:setKeys(0)
        for _ = 1, 900 do
            if moved() and idle() then break end
            wait(1)
        end
    end
    check(map() == destination, "the warp did not reach map " .. destination)
    wait(90)
    settle()
end

local function walk(w)
    for flag = 0, 7 do setFlag(FLAG_BADGE01_GET + flag, flag < w.badges) end
    warpTo(w.id, w.x, w.y, w.warp)
    check(at() == w.x .. "," .. w.y, w.name .. " did not start at its entrance")
    if w.safari then call("EnterSafariMode") end
    if w.scene > 0 then emu:write16(varAddress(w.scene), 1) end
    for i, step in ipairs(w.steps) do
        local kind, key, destination, x, y = step[1], step[2], step[3], step[4], step[5]
        setRepel(250) -- the level 100 lead keeps wild Pokemon away until the goal
        if kind == "move" then
            if not stepTo(key, x, y) then return false, i end
        elseif kind == "surf" then
            interact(key, function() local cx, cy = pos() return cx == x and cy == y end)
        elseif kind == "cut" or kind == "strength" or kind == "statue" then
            interact(key)
        elseif kind == "push" then
            emu:setKeys(KEYS[key])
            wait(20)
            emu:setKeys(0)
            wait(90)
            closeScripts()
        elseif kind == "warp" then
            local cx, cy = pos()
            warpBy(key, destination, map(), cx, cy)
        elseif kind == "fall" then
            -- Step back off the cracked ice and on again to break through it.
            local from = map()
            if not stepTo(key, step[6], step[7]) then return false, i end
            local bx, by = pos()
            local back = keyToward(key, x, y)
            emu:setKeys(back)
            for _ = 1, 40 do
                wait(1)
                local nx, ny = pos()
                if nx ~= bx or ny ~= by then break end
            end
            emu:setKeys(0)
            waitFor("fall through the ice", 1800, function() return map() == destination and map() ~= from end)
            wait(90)
            settle()
        end
    end
    return true, #w.steps
end

---------------------------------------------------------------------------
-- Surf and fishing
---------------------------------------------------------------------------
local function surfing()
    return (emu:read8(S.gPlayerAvatar) & PLAYER_SURFING) ~= 0
end

local function awaitBattle()
    waitFor("wild battle", 3000, function()
        return inBattle() and isCb2("BattleMainCB2") and emu:read16(S.gBattleMons + 0x58) ~= 0
    end)
end

local function snapshotRolls()
    return {land = rolls, water = rolled.water, fishing = rolled.fishing, level = rolled.level}
end

-- Species, level and which slot roll fired: "water" or "fishing" alone is the
-- expected answer. Each encounter must also roll exactly one level.
local function logBattle(tag, before)
    local species = emu:read16(S.gBattleMons + 0x58)
    local level = emu:read8(S.gBattleMons + 0x58 + 0x2A)
    check(rolled.level == before.level + 1, "the level was not rolled once")
    local used = {}
    if rolls > before.land then used[#used + 1] = "land" end
    if rolled.water > before.water then used[#used + 1] = "water" end
    if rolled.fishing > before.fishing then used[#used + 1] = "fishing" end
    log("aq_" .. tag, species .. ":" .. level .. ":" .. table.concat(used, "+"))
end

-- Surf to and fro one tile at a time until a battle starts.
local function surfMeet(cast, m)
    forcedBy.water, forcedBy.level = cast.roll, cast.level
    local before = snapshotRolls()
    emu:write16(S.gBattleMons + 0x58, 0)
    local key, started = RIGHT, false
    for _ = 1, 6000 do
        if inBattle() or not isCb2("CB2_Overworld") then started = true break end
        if idle() then
            local x = pos()
            if x <= m.left then key = RIGHT elseif x >= m.right then key = LEFT end
            emu:setKeys(key)
            for _ = 1, 16 do
                wait(1)
                if pos() ~= x or not idle() then break end
            end
            emu:setKeys(0)
        end
        wait(2)
    end
    check(started, "no wild encounter while surfing")
    awaitBattle()
    forcedBy.water, forcedBy.level = nil, nil
    check(map() == m.id and select(2, pos()) == m.y and surfing(), "left the water row on " .. m.name)
    logBattle(cast.tag, before)
end

local function face(direction)
    emu:setKeys(KEYS[direction])
    wait(4)
    emu:setKeys(0)
    wait(30)
end

-- Cast the registered rod until something bites, then press A on the hook.
local function fish(cast)
    emu:write16(sb1() + REGISTERED_ITEM_OFFSET, cast.rod)
    forcedBy.fishing, forcedBy.level = cast.roll, cast.level
    local before = snapshotRolls()
    emu:write16(S.gBattleMons + 0x58, 0)
    local x, y = pos()
    for attempt = 1, 40 do
        settle()
        press(SELECT, 60)
        check(not idle(), "the rod was not cast")
        -- On a hook the field controls unlock a moment before the battle
        -- transition, so only an idle field with no slot roll means no bite.
        for i = 1, 2400 do
            if rolled.fishing > before.fishing or idle() then break end
            if i % 20 == 0 then press(A, 2) else wait(1) end
        end
        if rolled.fishing > before.fishing then
            awaitBattle()
            forcedBy.fishing, forcedBy.level = nil, nil
            logBattle(cast.tag, before)
            return attempt
        end
        local cx, cy = pos()
        check(rolled.fishing == before.fishing and cx == x and cy == y, "a cast without a bite changed something")
    end
    check(false, "no bite in 40 casts")
end

-- Try the Surf prompt where the party cannot Surf.
local function refuseSurf(s)
    local x, y = pos()
    face(s.face)
    for _ = 1, 8 do press(A, 40) end
    for _ = 1, 8 do press(B, 20) end
    settle()
    local cx, cy = pos()
    log("nosurf_" .. s.name, (cx == x and cy == y and not surfing()) and "stayed" or "surfed")
end

local function aquatic(s)
    call("SetMonMoveSlot", S.gPlayerParty, s.noSurf and MOVE_PSYCHIC or MOVE_SURF, 2)
    local arrived, step = walk(s)
    closeScripts()
    local x, y = pos()
    check(arrived and map() == s.id and x == s.goalX and y == s.goalY,
          s.name .. " did not reach its spot, stopped at step " .. step)
    log("spot_" .. s.name, "arrived:" .. (surfing() and 1 or 0))
    setRepel(0)
    if s.noSurf then refuseSurf(s) end
    if s.method == "fish" then face(s.face) end
    emu:screenshot(CFG.dir .. "/spot_" .. s.name .. ".png")
    local casts = 0
    for _, cast in ipairs(s.casts) do
        if s.method == "surf" then
            surfMeet(cast, s.meet)
        else
            casts = casts + fish(cast)
        end
        if cast.shot then
            wait(600)
            emu:screenshot(CFG.dir .. "/" .. cast.tag .. ".png")
        end
        runAway()
    end
    if s.method == "fish" then log("casts_" .. s.name, casts) end
end

---------------------------------------------------------------------------
local function run()
    newGame()
    call("ZeroPlayerPartyMons")
    call("ScriptGiveMon", MEWTWO, 100)
    for slot, move in ipairs({MOVE_PSYCHIC, MOVE_CUT, MOVE_SURF, MOVE_STRENGTH}) do
        call("SetMonMoveSlot", S.gPlayerParty, move, slot - 1)
    end
    defeatTrainers()
    measureWeights()
    for _, rod in ipairs(CFG.rods) do call("AddBagItem", rod, 1) end

    for _, m in ipairs(CFG.maps) do
        warpTo(m.id, m.x, m.y)
        check(map() == m.id, "not on " .. m.name)
        for slot, roll in ipairs(CFG.slotRolls) do
            record(m.name .. "_" .. (slot - 1), m, roll, m.safari)
            if slot - 1 == m.shot then
                wait(600) -- past the battle transition, so the wild Pokemon is on screen
                emu:screenshot(CFG.dir .. "/" .. m.name .. ".png")
            end
            runAway()
        end
        if m.safari then call("ExitSafariMode") end
    end

    for _, s in ipairs(CFG.spots) do aquatic(s) end

    for _, w in ipairs(CFG.walks) do
        local arrived, step = walk(w)
        closeScripts()
        local x, y = pos()
        log("walk_" .. w.name, (arrived and "arrived" or "blocked") .. ":" .. map() .. ":" .. x .. ":" .. y
            .. ":" .. step)
        if w.scene > 0 then log("scene_" .. w.name, emu:read16(varAddress(w.scene))) end
        emu:screenshot(CFG.dir .. "/walk_" .. w.name .. ".png")
        if w.blocked then
            check(not arrived, w.name .. " should have been stopped")
        else
            check(arrived and map() == w.meet.id and x == w.goalX and y == w.goalY,
                  w.name .. " did not reach its goal, stopped at step " .. step)
            setRepel(0)
            record("met_" .. w.name, w.meet, w.roll, w.safari)
            runAway()
        end
        if w.safari then call("ExitSafariMode") end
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
