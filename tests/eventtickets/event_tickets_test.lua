-- Postgame event ticket test, autorun inside mGBA 0.11. run.py prepends a CFG
-- table (phase, options, symbols, constants, stub bytes, collision grids, log
-- and shot folder).
--
-- Battles, dialogue, the Hall of Fame, the credits, Continue, the ferry and the
-- saves are driven with button input. Game functions are called only to build a
-- starting state: the party, a warp, script variables and Bag contents.

local MAILBOX, STUB, SCRATCH = 0x0203FC00, 0x0203FD00, 0x0203FCC0 -- unused top of EWRAM
local A, B, START, RIGHT, LEFT, UP, DOWN = 1, 2, 8, 16, 32, 64, 128
local DIRS = {
    {name = "up", key = UP, dx = 0, dy = -1},
    {name = "down", key = DOWN, dx = 0, dy = 1},
    {name = "left", key = LEFT, dx = -1, dy = 0},
    {name = "right", key = RIGHT, dx = 1, dy = 0},
}
local BY = {}
for _, d in ipairs(DIRS) do BY[d.name] = d end
local S, C, M, O = CFG.sym, CFG.const, CFG.map, CFG.opts

local MEWTWO, MON_DATA_CHAMPION_RIBBON, MON_DATA_SPECIES_OR_EGG = 150, 67, 65
local KEY_ITEMS, KEY_SLOTS, ENCRYPTION_KEY, FLAGS = 0x3B8, 30, 0xF20, 0xEE0
local STARTMENU_BAG, STARTMENU_SAVE, QL_STATE_PLAYBACK = 2, 4, 2
local MAP_OFFSET = 7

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
    -- Rewritten each time: the soft reset after the credits clears EWRAM.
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
-- What the save holds
---------------------------------------------------------------------------
local function flag(id)
    return (emu:read8(sb1() + FLAGS + id // 8) >> (id % 8)) & 1
end

-- "quantity/slots" for one item in the Key Items pocket, and the slots in use.
local function keyItem(item)
    local key = emu:read32(emu:read32(S.gSaveBlock2Ptr) + ENCRYPTION_KEY) & 0xFFFF
    local quantity, slots, used = 0, 0, 0
    for i = 0, KEY_SLOTS - 1 do
        local slot = sb1() + KEY_ITEMS + 4 * i
        local id = emu:read16(slot)
        if id ~= 0 then used = used + 1 end
        if id == item then
            slots = slots + 1
            quantity = quantity + (emu:read16(slot + 2) ~ key)
        end
    end
    return quantity .. "/" .. slots, used
end

local function state()
    local mystic, used = keyItem(C.ITEM_MYSTIC_TICKET)
    local aurora = keyItem(C.ITEM_AURORA_TICKET)
    return string.format("clear:%d mystic:%s aurora:%s shipM:%d shipA:%d recvM:%d recvA:%d keys:%d",
        flag(C.FLAG_SYS_GAME_CLEAR), mystic, aurora,
        flag(C.FLAG_ENABLE_SHIP_NAVEL_ROCK), flag(C.FLAG_ENABLE_SHIP_BIRTH_ISLAND),
        flag(C.FLAG_RECEIVED_MYSTIC_TICKET), flag(C.FLAG_RECEIVED_AURORA_TICKET), used)
end

local function record(label) log(label, state()) end

local function ribbons()
    local count = emu:read8(S.gPlayerPartyCount)
    local with = 0
    for i = 0, count - 1 do
        if call("GetMonData3", S.gPlayerParty + 100 * i, MON_DATA_CHAMPION_RIBBON, 0) & 0xFF ~= 0 then
            with = with + 1
        end
    end
    return with .. "/" .. count
end

---------------------------------------------------------------------------
-- Watching the game
---------------------------------------------------------------------------
local seen, choice = {}, nil

local function once(label, name, action)
    emu:setBreakpoint(function()
        if not seen[label] then
            seen[label] = true
            action()
        end
    end, S[name])
end

local function watch()
    once("hofEntry", "EnterHallOfFame", function() record("before_hof") end)
    once("hofScreen", "CB2_DoHallOfFameScreen", function() record("after_hof") end)
    -- On entry the save has been loaded and nothing has been granted yet.
    once("continued", "CB2_ContinueSavedGame", function() record("at_continue") end)
    once("recap", "CB2_EnterFieldFromQuestLog", function() record("at_continue") end)
    emu:setBreakpoint(function() choice = emu:readRegister("r2") end, S.ScriptMenu_Multichoice)
end

local function hasContinued() return seen.continued or seen.recap end

---------------------------------------------------------------------------
-- Field helpers
---------------------------------------------------------------------------
local function idle()
    return isCb2("CB2_Overworld") and emu:read8(S.sLockFieldControls) == 0
        and emu:read8(S.gQuestLogState) < QL_STATE_PLAYBACK -- recording is normal play
end

-- Idle for a while, so a script or warp that is about to start is not missed.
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

-- Read through any scene that starts on arrival, such as the one in Pallet Town
-- after the first League clear.
local function dismiss()
    for _ = 1, 60 do
        wait(40)
        if idle() then break end
        press(B, 40)
    end
    settle()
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

-- From the title screen: Continue, then skip any recap of earlier play.
local function throughContinue()
    for _ = 1, 1500 do
        if hasContinued() then break end
        press(A, 40)
    end
    check(hasContinued(), "Continue never ran")
    for _ = 1, 12 do press(B, 60) end
    toOverworld()
    dismiss()
end

local function continueGame()
    wait(700)
    log("load_status", emu:read16(S.gSaveFileStatus))
    throughContinue()
    record("playable")
end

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

local function face(name)
    emu:setKeys(BY[name].key)
    wait(12)
    emu:setKeys(0)
    wait(20)
end

-- Press a direction into a warp and wait for the other map.
local function warpThrough(name, destination)
    emu:setKeys(BY[name].key)
    for _ = 1, 90 do
        coroutine.yield()
        if map() == destination or emu:read8(S.sLockFieldControls) ~= 0 then break end
    end
    emu:setKeys(0)
    waitFor("warp", 1200, function() return map() == destination end)
    wait(60)
    settle()
end

local function warpTo(destination, x, y)
    call("SetWarpDestination", destination % 256, destination // 256, 0xFFFFFFFF, x, y)
    call("DoWarp")
    wait(60)
    waitFor("warp", 1200, function() return map() == destination end)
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
    record("saved")
end

local function bagScreenshot()
    press(START, 40)
    for _ = 1, 10 do
        if emu:read8(S.sStartMenuOrder + emu:read8(S.sStartMenuCursorPos)) == STARTMENU_BAG then break end
        press(DOWN, 15)
    end
    press(A, 120)
    press(RIGHT, 60) -- ITEMS to KEY ITEMS
    shot("key-items")
    for _ = 1, 4 do press(B, 90) end
    toOverworld()
    settle()
end

local function giveParty(species, level)
    call("ZeroPlayerPartyMons")
    call("ScriptGiveMon", species, level)
end

---------------------------------------------------------------------------
-- Elite Four, Champion, Hall of Fame and credits
---------------------------------------------------------------------------
local function fightBattle()
    for _ = 1, 60 do
        if inBattle() then break end
        press(A, 40)
    end
    check(inBattle(), "no battle started")
    for _ = 1, 4000 do
        if not inBattle() and isCb2("CB2_Overworld") then return end
        press(A, 12)
    end
    check(false, "battle did not finish")
end

local function beat(x, y, label)
    walkTo(x, y)
    face("up")
    fightBattle()
    log("beat_" .. label, 1)
    for _ = 1, 40 do
        if idle() then break end
        press(B, 40)
    end
    settle()
end

local function keepHealthy()
    callbacks:add("frame", function()
        if not inBattle() then return end
        local mon = S.gBattleMons
        if emu:read16(mon + 0x2C) == 0 then return end
        emu:write16(mon + 0x28, emu:read16(mon + 0x2C))
        for i = 0, 3 do emu:write8(mon + 0x24 + i, 10) end
    end)
end

-- After the champion: Oak, the Hall of Fame room, its save, the credits, the
-- reset to the title screen, and Continue.
local function toContinueFromHallOfFame()
    for _ = 1, 3000 do
        if hasContinued() then break end
        press(A, 40)
    end
    check(seen.hofEntry and seen.hofScreen, "the Hall of Fame did not run")
    check(hasContinued(), "Continue never ran after the credits")
    for _ = 1, 12 do press(B, 60) end
    toOverworld()
    dismiss()
    log("after_credits_map", map() == M.PALLET_TOWN and "PalletTown" or map())
    record("playable")
end

local function playLeague()
    giveParty(MEWTWO, 100)
    for slot, move in ipairs({94, 85, 58, 53}) do -- Psychic, Thunderbolt, Ice Beam, Flamethrower
        call("SetMonMoveSlot", S.gPlayerParty, move, slot - 1)
    end
    keepHealthy()
    warpTo(M.LORELEI, 6, 12)
    settle()
    beat(6, 6, "lorelei")
    walkTo(6, 3)
    warpThrough("up", M.BRUNO)
    beat(6, 6, "bruno")
    walkTo(6, 3)
    warpThrough("up", M.AGATHA)
    beat(6, 6, "agatha")
    walkTo(6, 3)
    warpThrough("up", M.LANCE)
    beat(6, 9, "lance")
    walkTo(6, 6)
    record("before_champion")
    emu:setKeys(UP)
    waitFor("champion's room", 1200, function() return map() == M.CHAMPION end)
    emu:setKeys(0)
    fightBattle()
    log("beat_champion", 1)
    toContinueFromHallOfFame()
end

-- A repeat or test clear: the Hall of Fame room runs its own script.
local function enterHallOfFameRoom()
    warpTo(M.HALL_OF_FAME, 5, 12)
    wait(120)
    toContinueFromHallOfFame()
end

---------------------------------------------------------------------------
-- Vermilion ferry
---------------------------------------------------------------------------
local MENUS = {}
for _, name in ipairs({"SEVII_NAVEL", "SEVII_BIRTH", "SEVII_NAVEL_BIRTH", "SEAGALLOP_123", "SEAGALLOP_VERMILION"}) do
    MENUS[C["MULTICHOICE_" .. name]] = name
end

local function menuName() return choice and (MENUS[choice] or ("menu " .. choice)) or "none" end

local function toPier()
    call("VarSet", C.VAR_MAP_SCENE_VERMILION_CITY, 3) -- the S.S. Anne has left
    call("VarSet", C.VAR_VERMILION_CITY_TICKET_CHECK_TRIGGER, 0)
    warpTo(M.VERMILION, 23, 32)
    wait(60)
    settle()
end

-- Step onto the boarding tile and read until a menu opens or the sailor sends
-- the player back.
local function board()
    choice = nil
    check(step("down"), "could not step to the ferry")
    for _ = 1, 40 do
        if choice or idle() then break end
        press(A, 45)
    end
    wait(30)
    return menuName()
end

local function leaveMenu()
    for _ = 1, 20 do
        press(B, 45)
        if idle() then break end
    end
    settle()
end

local function pick(index)
    for _ = 1, index do press(DOWN, 15) end
    press(A, 40)
end

local function arrive(destination)
    for _ = 1, 40 do
        if map() == destination then break end
        press(A, 45)
    end
    waitFor("arrival", 3000, function() return map() == destination end)
    wait(120)
    settle()
end

-- In an island harbor, talk to the ferry sailor and take the Vermilion trip.
local function sailHome(label)
    face("down")
    choice = nil
    for _ = 1, 20 do
        if choice then break end
        press(A, 45)
    end
    log(label .. "_return_menu", menuName())
    check(menuName() == "SEAGALLOP_VERMILION", "no return menu")
    pick(0)
    arrive(M.VERMILION)
    log(label .. "_returned", "Vermilion " .. at())
end

local ISLANDS = {
    navel = {harbor = "NAVEL_HARBOR", exterior = "NAVEL_EXTERIOR"},
    birth = {harbor = "BIRTH_HARBOR", exterior = "BIRTH_EXTERIOR"},
}

-- Sail out, walk onto the island, walk back and sail home.
local function roundTrip(label, index)
    local island = ISLANDS[label]
    toPier()
    board()
    pick(index)
    arrive(M[island.harbor])
    log(label .. "_arrived", "harbor " .. at())
    shot(label .. "-harbor")
    walkTo(8, 3)
    warpThrough("up", M[island.exterior])
    log(label .. "_island", "exterior " .. at())
    shot(label .. "-island")
    return island
end

local function backToHarbor(island)
    local x, y = pos()
    local wx, wy = CFG.pier[map()][1], CFG.pier[map()][2]
    if x == wx and y == wy then check(step("up"), "could not step off the warp") end
    walkTo(wx, wy - 1)
    warpThrough("down", M[island.harbor])
    walkTo(8, 5)
end

---------------------------------------------------------------------------
-- Phases
---------------------------------------------------------------------------
local PHASES = {}

-- New game, the League with button input, the credits, Continue, then save.
function PHASES.clear()
    newGame()
    record("new_game")
    playLeague()
    log("ribbons", ribbons())
    bagScreenshot()
    save()
end

-- A Hall of Fame entry from a new game or a save, then Continue and save.
function PHASES.hof()
    if O.new then
        newGame()
        giveParty(MEWTWO, 100)
    else
        continueGame()
        seen.continued, seen.recap = nil, nil
    end
    if O.ribbon then
        emu:write8(SCRATCH, 1)
        call("SetMonData", S.gPlayerParty, MON_DATA_CHAMPION_RIBBON, SCRATCH)
    end
    log("ribbons_before", ribbons())
    record("start")
    enterHallOfFameRoom()
    log("ribbons", ribbons())
    save()
end

-- A save made before any League clear.
function PHASES.fresh()
    newGame()
    giveParty(MEWTWO, 100)
    record("new_game")
    save()
end

-- Continue, optionally edit the Bag, save.
function PHASES.load()
    continueGame()
    log("ribbons", ribbons())
    for _, item in ipairs(O.add or {}) do
        check(call("AddBagItem", item, 1) & 0xFF == 1, "could not add item " .. item)
    end
    for _, item in ipairs(O.remove or {}) do
        check(call("RemoveBagItem", item, 1) & 0xFF == 1, "could not remove item " .. item)
    end
    if O.bag then bagScreenshot() end
    record("edited")
    save()
end

-- What the sailor offers at each stage of the Sevii quest, then each island.
function PHASES.ferry()
    continueGame()
    for _, stage in ipairs({{"nopass", 0}, {"tripass", 1}, {"rainbow", 5}}) do
        call("VarSet", C.VAR_MAP_SCENE_ONE_ISLAND_POKEMON_CENTER_1F, stage[2])
        toPier()
        log("menu_" .. stage[1], board())
        shot("menu-" .. stage[1])
        leaveMenu()
        log("after_menu_" .. stage[1], at())
    end
    for _, trip in ipairs(O.trips) do
        local island = roundTrip(trip[1], trip[2])
        backToHarbor(island)
        sailHome(trip[1])
    end
    record("final")
    save()
end

-- Sail to Navel Rock and save on the island.
function PHASES.navelSave()
    continueGame()
    call("VarSet", C.VAR_MAP_SCENE_ONE_ISLAND_POKEMON_CENTER_1F, 5)
    roundTrip("navel", 1)
    save()
    log("saved_at", map() == M.NAVEL_EXTERIOR and ("NavelRock exterior " .. at()) or map())
end

-- Continue on Navel Rock, sail home, and see what Vermilion offers.
function PHASES.navelReturn()
    continueGame()
    log("continued_at", map() == M.NAVEL_EXTERIOR and ("NavelRock exterior " .. at()) or map())
    shot("continued-on-navel")
    backToHarbor(ISLANDS.navel)
    sailHome("navel")
    toPier()
    log("menu_rainbow", board())
    shot("menu-after-return")
    leaveMenu()
    record("final")
    save()
end

---------------------------------------------------------------------------
-- Town Map
---------------------------------------------------------------------------
local SELECT, REGISTERED_ITEM = 4, 0x296
-- Cursor tiles of the two islands on their region map pages.
local CURSOR = {navel = {10, 8}, birth = {18, 13}}

local function moveCursor(target)
    local x, y = CURSOR[target][1], CURSOR[target][2]
    for _ = 1, 60 do
        local cursor = emu:read32(S.sMapCursor)
        local cx, cy = s16(cursor), s16(cursor + 2)
        if cx == x and cy == y then return end
        press(cx < x and RIGHT or cx > x and LEFT or cy < y and DOWN or UP, 24)
    end
    check(false, "cursor never reached " .. target)
end

-- What the game names the tile under the cursor.
local function cursorName()
    local mapsec = call("GetMapsecUnderCursor") & 0xFF
    local names = {[C.MAPSEC_NAVEL_ROCK] = "NavelRock", [C.MAPSEC_BIRTH_ISLAND] = "BirthIsland", [C.MAPSEC_NONE] = "none"}
    return names[mapsec] or tostring(mapsec)
end

local function townMap(label, target)
    press(SELECT, 240)
    moveCursor(target)
    wait(30)
    log(label, cursorName())
    shot(label)
    for _ = 1, 3 do
        if isCb2("CB2_Overworld") then break end
        press(B, 120)
    end
    toOverworld()
    settle()
end

-- Visit islands, then read their names on the Town Map.
function PHASES.map()
    continueGame()
    call("AddBagItem", C.ITEM_TOWN_MAP, 1)
    emu:write16(sb1() + REGISTERED_ITEM, C.ITEM_TOWN_MAP)
    for _, island in ipairs(O.visit) do
        local name = string.upper(island) .. "_EXTERIOR"
        warpTo(M[name], CFG.door[name][1], CFG.door[name][2])
        wait(120)
        settle()
    end
    log("visited", string.format("navel:%d birth:%d", flag(C.FLAG_WORLD_MAP_NAVEL_ROCK_EXTERIOR),
        flag(C.FLAG_WORLD_MAP_BIRTH_ISLAND_EXTERIOR)))
    for _, look in ipairs(O.looks) do
        warpTo(M[look[1]], CFG.door[look[1]][1], CFG.door[look[1]][2])
        wait(120)
        settle()
        townMap("name_from_" .. look[1] .. "_at_" .. look[2], look[2])
    end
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
        log("done", 1)
    end
end)
