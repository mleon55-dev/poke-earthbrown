-- Four Island Day Care fence test, autorun inside mGBA 0.11. run.py prepends a
-- CFG table (phase, symbols, stub bytes, collision grids, log and shot folder).
--
-- The player walks with button input. The Pokemon are deposited through the Day
-- Care woman, the Egg comes from walking, and saves use the Start menu. Game
-- functions are called only to set up the party, to reach Four Island, and, in
-- the "trap" and "sweep" phases, to load the map with the player on a tile that
-- no in-game warp lands on.

local MAILBOX, STUB = 0x0203FC00, 0x0203FD00 -- unused top of EWRAM
local A, B, START = 1, 2, 8
local DIRS = {
    {name = "up", key = 64, dx = 0, dy = -1},
    {name = "down", key = 128, dx = 0, dy = 1},
    {name = "left", key = 32, dx = -1, dy = 0},
    {name = "right", key = 16, dx = 1, dy = 0},
}
local BY = {}
for _, d in ipairs(DIRS) do BY[d.name] = d end
local OPPOSITE = {up = "down", down = "up", left = "right", right = "left"}
local S = CFG.sym

local MAP_OFFSET = 7
local FOUR_ISLAND, DAY_CARE = 3 + 15 * 256, 35 + 0 * 256 -- group | num << 8
local DITTO, RATTATA, PIDGEY, SPECIES_EGG, MON_DATA_SPECIES_OR_EGG = 132, 19, 16, 412, 65
local FLAG_SYS_POKEMON_GET, FLAG_PENDING_DAYCARE_EGG = 0x828, 0x266
local VAR_MAP_SCENE_FOUR_ISLAND = 0x4086
local TEMPLATES, TEMPLATE_SIZE, FLAGS = 0x8E0, 0x18, 0xEE0
local STARTMENU_SAVE, QL_STATE_PLAYBACK = 4, 2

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

local shots = 0
local function shot(name)
    shots = shots + 1
    emu:screenshot(string.format("%s/%02d-%s.png", CFG.dir, shots, name))
end

local function cb2() return emu:read32(S.gMain + 4) end
local function isCb2(name) return cb2() == S[name] + 1 end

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
        shot("failed")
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
    emu:write32(MAILBOX, S[name] + 1)
    for i = 1, 8 do emu:write32(MAILBOX + 4 * i, args[i] or 0) end
    emu:write32(MAILBOX + 36, emu:read32(S.gMain)) -- callback1 to restore
    emu:write32(MAILBOX + 44, 0)
    emu:write32(S.gMain, STUB + 1)
    waitFor(name, 600, function() return emu:read32(MAILBOX + 44) == 1 end)
    return emu:read32(MAILBOX + 40)
end

local function idle()
    return isCb2("CB2_Overworld") and emu:read8(S.sLockFieldControls) == 0
        and emu:read8(S.gQuestLogState) < QL_STATE_PLAYBACK -- recording is normal play
end

-- Idle for a while, so a script or warp that is about to start is not missed.
local function settle()
    local calm = 0
    waitFor("field idle", 1800, function()
        calm = idle() and calm + 1 or 0
        return calm >= 30
    end)
end

local function partyCount() return emu:read8(S.gPlayerPartyCount) end

local function eggPending()
    return emu:read8(sb1() + FLAGS + FLAG_PENDING_DAYCARE_EGG // 8) & (1 << (FLAG_PENDING_DAYCARE_EGG % 8)) ~= 0
end

---------------------------------------------------------------------------
-- The Day Care Man
---------------------------------------------------------------------------
local function template()
    for i = 0, 63 do
        local t = sb1() + TEMPLATES + TEMPLATE_SIZE * i
        if emu:read8(t) == 1 then return s16(t + 4), s16(t + 6) end
    end
end

local function object()
    for i = 0, 15 do
        local o = S.gObjectEvents + 0x24 * i
        if emu:read32(o) & 1 == 1 and emu:read8(o + 8) == 1
            and emu:read8(o + 10) + 256 * emu:read8(o + 9) == FOUR_ISLAND then
            return s16(o + 0x10) - MAP_OFFSET, s16(o + 0x12) - MAP_OFFSET
        end
    end
end

-- "x,y" of the man, checking that the loaded object agrees with its template.
local function man()
    local x, y = template()
    check(x, "no Day Care Man on this map")
    local ox, oy = object()
    if ox and (ox ~= x or oy ~= y) then
        check(false, string.format("man object %d,%d but template %d,%d", ox, oy, x, y))
    end
    return string.format("%d,%d", x, y), ox ~= nil
end

local function record(label)
    log(label, string.format("player:%s man:%s egg:%d party:%d", at(), (man()), eggPending() and 1 or 0, partyCount()))
end

---------------------------------------------------------------------------
-- Walking
---------------------------------------------------------------------------
local function occupied()
    local blocked = {}
    for i = 0, 15 do
        local o = S.gObjectEvents + 0x24 * i
        local flags = emu:read32(o)
        if flags & 1 == 1 and flags & 0x10000 == 0 then -- active, not the player
            blocked[(s16(o + 0x10) - MAP_OFFSET) .. "," .. (s16(o + 0x12) - MAP_OFFSET)] = true
        end
    end
    return blocked
end

-- Hold one direction until the player changes tile; false if something blocks.
local function step(name)
    local x, y = pos()
    emu:setKeys(BY[name].key)
    local moved = false
    for _ = 1, 40 do
        coroutine.yield()
        local nx, ny = pos()
        if nx ~= x or ny ~= y then moved = true break end
    end
    emu:setKeys(0)
    wait(18)
    local nx, ny = pos()
    if moved then
        check(nx == x + BY[name].dx and ny == y + BY[name].dy, "step " .. name .. " moved to the wrong tile")
    end
    return moved
end

local function path(tx, ty)
    local grid = CFG.grid[map()]
    local blocked = occupied()
    local sx, sy = pos()
    local queue, from = {{sx, sy}}, {[sx .. "," .. sy] = {}}
    local head = 1
    while queue[head] do
        local x, y = queue[head][1], queue[head][2]
        head = head + 1
        if x == tx and y == ty then break end
        for _, d in ipairs(DIRS) do
            local nx, ny = x + d.dx, y + d.dy
            local key = nx .. "," .. ny
            if not from[key] and grid[ny + 1] and grid[ny + 1]:sub(nx + 1, nx + 1) == "." and not blocked[key] then
                from[key] = {x, y, d.name}
                queue[#queue + 1] = {nx, ny}
            end
        end
    end
    if not from[tx .. "," .. ty] then return nil end
    local steps, x, y = {}, tx, ty
    while x ~= sx or y ~= sy do
        local back = from[x .. "," .. y]
        table.insert(steps, 1, back[3])
        x, y = back[1], back[2]
    end
    return steps
end

local function walkTo(tx, ty)
    local steps = path(tx, ty)
    check(steps, "no path to " .. tx .. "," .. ty)
    for _, name in ipairs(steps) do check(step(name), "blocked walking " .. name) end
    wait(10)
end

-- Turn toward a neighbour that holds an object or wall, without moving.
local function face(name)
    local x, y = pos()
    emu:setKeys(BY[name].key)
    wait(12)
    emu:setKeys(0)
    wait(20)
    local nx, ny = pos()
    check(nx == x and ny == y, "moved while turning " .. name)
end

-- Press a direction at a warp and wait for the other map.
local function warpThrough(name, destination)
    emu:setKeys(BY[name].key)
    for _ = 1, 40 do
        coroutine.yield()
        if emu:read8(S.sLockFieldControls) ~= 0 then break end
    end
    emu:setKeys(0)
    waitFor("warp", 900, function() return map() == destination end)
    settle()
end

local function enterDayCare()
    walkTo(12, 14)
    warpThrough("up", DAY_CARE)
end

local function leaveDayCare()
    walkTo(4, 7)
    warpThrough("down", FOUR_ISLAND)
end

local function reenter()
    enterDayCare()
    leaveDayCare()
end

-- Reachable tiles, found only by pressing directions and seeing what moves.
-- Stops as soon as the player gets south of the gate, to (16, 15) or beyond.
local function explore()
    local seen, count, escaped = {}, 0, false
    local function visit()
        local x, y = pos()
        local key = x .. "," .. y
        seen[key] = true
        count = count + 1
        check(count < 150, "exploration left the Day Care area")
        if y >= 15 then escaped = true return end
        for _, d in ipairs(DIRS) do
            if not seen[(x + d.dx) .. "," .. (y + d.dy)] and step(d.name) then
                visit()
                if escaped then return end
                check(step(OPPOSITE[d.name]), "could not step back")
            end
        end
    end
    visit()
    return escaped, count
end

---------------------------------------------------------------------------
-- Dialogue
---------------------------------------------------------------------------
local function pressUntil(what, key, predicate)
    for _ = 1, 120 do
        if predicate() then return end
        press(key, 40)
    end
    check(false, "dialogue never reached: " .. what)
end

local function finishDialogue()
    for _ = 1, 60 do
        press(B, 40)
        if idle() then break end
    end
    settle()
end

local function talk()
    press(A, 60)
    check(emu:read8(S.sLockFieldControls) ~= 0, "nobody answered")
end

local function deposit()
    walkTo(2, 4)
    face("up")
    talk()
    pressUntil("two deposits", A, function() return partyCount() == 1 end)
    finishDialogue()
end

local function acceptEgg()
    local before = partyCount()
    talk()
    shot("egg-offer")
    pressUntil("receiving the Egg", A, function() return partyCount() == before + 1 end)
    finishDialogue()
    check(not eggPending(), "Egg still pending after receiving it")
    local species = call("GetMonData3", S.gPlayerParty + 100 * before, MON_DATA_SPECIES_OR_EGG, 0)
    check(species == SPECIES_EGG, "party member " .. before .. " is not an Egg")
    log("egg_received", "party:" .. partyCount())
end

local function withdraw()
    walkTo(2, 4)
    face("up")
    local before = partyCount()
    talk()
    pressUntil("withdrawal", A, function() return partyCount() == before + 1 end)
    finishDialogue()
    log("withdrawn", "party:" .. partyCount())
end

---------------------------------------------------------------------------
-- Saving and loading
---------------------------------------------------------------------------
local function save()
    local counter = emu:read32(S.gSaveCounter)
    press(START, 40)
    local found = false
    for _ = 1, 10 do
        if emu:read8(S.sStartMenuOrder + emu:read8(S.sStartMenuCursorPos)) == STARTMENU_SAVE then
            found = true
            break
        end
        press(BY.down.key, 15)
    end
    check(found, "SAVE not in the Start menu")
    press(A, 60)
    pressUntil("saved", A, function() return emu:read32(S.gSaveCounter) ~= counter and idle() end)
    wait(120)
    log("saved", at())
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
    for _, name in ipairs({"CB2_ContinueSavedGame", "CB2_EnterFieldFromQuestLog"}) do
        local seen = false
        emu:setBreakpoint(function()
            if not seen then log("continued_by_" .. name, 1) end
            seen = true
        end, S[name])
    end
    wait(700)
    log("load_status", emu:read16(S.gSaveFileStatus))
    for _ = 1, 200 do
        if isCb2("CB2_Overworld") then break end
        press(A, 40)
    end
    for _ = 1, 12 do press(B, 60) end -- skip the recap of earlier play
    toOverworld()
    settle()
end

local function warpTo(x, y)
    call("SetWarpDestination", FOUR_ISLAND % 256, FOUR_ISLAND // 256, 0xFFFFFFFF, x, y)
    call("DoWarp")
    wait(60)
    waitFor("warp", 900, idle)
    wait(20)
    local px, py = pos()
    check(map() == FOUR_ISLAND and px == x and py == y, "warp did not reach " .. x .. "," .. y)
end

---------------------------------------------------------------------------
-- Phases
---------------------------------------------------------------------------
local PHASES = {}

-- New game to an Egg waiting, with the player in front of the man, who has not
-- moved because the map has not reloaded.
function PHASES.build()
    newGame()
    call("FlagSet", FLAG_SYS_POKEMON_GET)
    call("VarSet", VAR_MAP_SCENE_FOUR_ISLAND, 1) -- the rival's arrival scene is done
    call("ZeroPlayerPartyMons")
    call("ScriptGiveMon", DITTO, 20)
    call("ScriptGiveMon", RATTATA, 20)
    call("ScriptGiveMon", PIDGEY, 20)
    call("SetWarpDestination", FOUR_ISLAND % 256, FOUR_ISLAND // 256, 0xFFFFFFFF, 18, 21)
    call("DoWarp")
    wait(60)
    waitFor("Four Island", 1200, function() return map() == FOUR_ISLAND and idle() end)
    record("arrived")
    enterDayCare()
    deposit()
    leaveDayCare()
    check(partyCount() == 1 and not eggPending(), "deposit failed")
    record("deposited")
    walkTo(12, 15)
    local frames, heading = 0, "right"
    while not eggPending() do
        local x = pos()
        if x >= 15 then heading = "left" elseif x <= 9 then heading = "right" end
        emu:setKeys(BY[heading].key)
        coroutine.yield()
        frames = frames + 1
        check(frames < 250000, "no Egg after walking")
        check(idle(), "walking was interrupted")
    end
    emu:setKeys(0)
    wait(30)
    log("egg_after_frames", frames)
    record("egg_ready")
    walkTo(16, 14)
    face("up")
    record("in_front")
    shot("egg-ready-man-unmoved")
    save()
end

-- Continue that save, let the map reload so the man steps forward, try every
-- way past him, then take the Egg and use the Day Care as usual.
function PHASES.approach()
    continueGame()
    record("continued")
    face("up")
    reenter()
    record("reentered")
    walkTo(16, 15)
    face("up")
    shot("man-stepped-forward")
    local function blocked(from, direction)
        walkTo(from[1], from[2])
        local moved = step(direction)
        log("try_" .. from[1] .. "_" .. from[2] .. "_" .. direction, moved and ("moved to " .. at()) or "blocked")
        if moved then check(step(OPPOSITE[direction]), "could not step back") end
    end
    blocked({16, 15}, "up")    -- into the man
    blocked({15, 14}, "right") -- into the man
    blocked({17, 14}, "left")  -- into the man
    blocked({15, 14}, "up")    -- fence
    blocked({17, 14}, "up")    -- fence
    log("path_to_gate", path(16, 13) and "found" or "none")
    log("path_to_pen", path(16, 10) and "found" or "none")
    walkTo(16, 15)
    face("up")
    save()
    acceptEgg()
    record("after_egg")
    walkTo(12, 15)
    reenter()
    record("reentered_without_egg")
    walkTo(16, 14)
    face("up")
    talk()
    finishDialogue()
    record("checked_on_mons")
    enterDayCare()
    withdraw()
    leaveDayCare()
    record("after_withdraw")
    walkTo(18, 21) -- the Pokemon Center door is the other way out and back in
    warpThrough("up", CFG.center)
    walkTo(CFG.centerExit[1], CFG.centerExit[2])
    warpThrough("down", FOUR_ISLAND)
    record("after_center")
    walkTo(16, 14)
    record("final")
end

local function tryToLeave(label)
    local start = at()
    local escaped, tiles = explore()
    log(label .. "_explore", string.format("from:%s escaped:%d tiles:%d end:%s", start, escaped and 1 or 0, tiles, at()))
    return escaped
end

-- Load the map with the player on the tile the man steps to. No in-game warp
-- lands there.
function PHASES.trap()
    continueGame()
    check(eggPending(), "no Egg waiting")
    warpTo(16, 14)
    record("loaded_on_his_tile")
    shot("loaded-on-his-tile")
    check(step("up"), "could not step north from his tile")
    record("at_gate")
    shot("behind-him")
    for _, name in ipairs({"down", "left", "right"}) do
        local moved = step(name)
        log("gate_" .. name, moved and ("moved to " .. at()) or "blocked")
        if moved then check(step(OPPOSITE[name]), "could not step back") end
    end
    check(step("up"), "could not go on into the pen")
    tryToLeave("pen")
    walkTo(16, 12)
    record("saving_behind")
    save()
end

-- Continue a save made on or behind the gate.
function PHASES.recover()
    continueGame()
    record("continued")
    shot("continued")
    if tryToLeave("continued") then
        walkTo(12, 15)
        reenter()
        record("reentered")
        log("path_to_pen", path(16, 10) and "found" or "none")
        walkTo(16, 15)
        face("up")
        acceptEgg()
        record("after_egg")
        walkTo(12, 15)
        save()
    end
end

-- Continue a save and only report what is there.
function PHASES.load()
    continueGame()
    record("continued")
    shot("continued")
    log("path_to_outside", path(12, 15) and "found" or "none")
end

-- Where does the man stand after a map load, for each tile the player could be
-- on around the fence, with and without an Egg waiting?
function PHASES.sweep()
    continueGame()
    for egg = 1, 0, -1 do
        for _, tile in ipairs(CFG.tiles) do
            call(egg == 1 and "FlagSet" or "FlagClear", FLAG_PENDING_DAYCARE_EGG)
            warpTo(tile[1], tile[2])
            local where, loaded = man()
            check(loaded, "man not loaded")
            log(string.format("sweep_%d_%d_%d", egg, tile[1], tile[2]), where)
        end
    end
end

local main = coroutine.create(function()
    wait(1)
    for i, byte in ipairs(CFG.stub) do emu:write8(STUB + i - 1, byte) end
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
        log("done", 1)
    end
end)
