-- Pokedex fishing-area test, autorun inside mGBA 0.11. run.py prepends a CFG
-- table (symbols, stub bytes, species to open, flags, log and save folder).
-- Only setup (new game, Pokedex entries, flags) calls game functions. The start
-- menu and the Pokedex are driven with button presses.
--
-- The script records what the game produced. run.py judges it.

local MAILBOX, STUB = 0x0203FC00, 0x0203FD00 -- unused top of EWRAM
local A, B, START, RIGHT, LEFT, UP, DOWN = 1, 2, 8, 16, 32, 64, 128
local S = CFG.sym

local TASK_SIZE, NUM_TASKS = 40, 16
local FLAG_SET_SEEN, FLAG_SET_CAUGHT = 2, 3
local MODE_NUMERICAL_NATIONAL = 14 -- DEX_CATEGORY_COUNT + DEX_ORDER_NUMERICAL_NATIONAL
local PAGE = 9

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

local function findTask(name)
    for i = 0, NUM_TASKS - 1 do
        local task = S.gTasks + TASK_SIZE * i
        if emu:read8(task + 4) == 1 and emu:read32(task) == S[name] + 1 then return task end
    end
end

local function fading() return emu:read8(S.gPaletteFade + 7) >= 0x80 end

---------------------------------------------------------------------------
-- Probes
---------------------------------------------------------------------------
local areas, searched = {}, {}
local fishCalls, fishMin, fishMax = 0, nil, nil

local function watch()
    emu:setBreakpoint(function()
        searched[#searched + 1] = emu:readRegister("r0")
    end, S.GetSpeciesPokedexAreaMarkers)
    emu:setBreakpoint(function()
        areas[#areas + 1] = emu:readRegister("r1")
    end, S.GetAreaMarkerSubsprite)
    -- How many slots the game asks to scan in a fishing table.
    local fishing = {}
    for _, address in ipairs(CFG.fishingInfos) do fishing[address] = true end
    emu:setBreakpoint(function()
        if not fishing[emu:readRegister("r0")] then return end
        local count = emu:readRegister("r2")
        fishCalls = fishCalls + 1
        fishMin = math.min(fishMin or count, count)
        fishMax = math.max(fishMax or count, count)
    end, S.IsSpeciesInEncounterTable)
end

---------------------------------------------------------------------------
-- Pokedex navigation
---------------------------------------------------------------------------
-- Value of the highlighted item of the one active list menu.
local function listItem()
    local task = findTask("ListMenuDummyTask")
    if not task then return nil end
    local menu = task + 8
    local position = emu:read16(menu + 24) + emu:read16(menu + 26)
    return emu:read32(emu:read32(menu) + 8 * position + 4), position
end

local function listReady() return listItem() ~= nil and not fading() end

local function openDex()
    press(START, 40)
    check(findTask("Task_StartMenuHandleInput"), "start menu did not open")
    press(A, 10) -- POKeDEX is the first entry
    waitFor("Pokedex contents", 900, listReady)
    wait(60)
    for _ = 1, 30 do
        if listItem() == MODE_NUMERICAL_NATIONAL then break end
        press(DOWN, 10)
    end
    check(listItem() == MODE_NUMERICAL_NATIONAL, "national numerical order not found")
    press(A, 10)
    waitFor("number list", 900, function() return findTask("Task_DexScreen_NumericalOrder") and listReady() end)
    wait(60)
end

local function moveTo(species)
    for _ = 1, 500 do
        local value, position = listItem()
        check(value, "number list closed")
        if value % 0x10000 == species then
            check((value >> 16) & 1 == 1, "species is not marked seen")
            return
        end
        local delta = species - 1 - position -- species up to 251 equal their number
        if delta >= PAGE then press(RIGHT, 6)
        elseif delta <= -PAGE then press(LEFT, 6)
        elseif delta > 0 then press(DOWN, 6)
        else press(UP, 6) end
    end
    error("never reached species " .. species)
end

local function entryPage()
    return findTask("Task_DexScreen_ShowMonPage") and not findTask("Task_ShowAreaMarkers") and not fading()
end

-- Press A on the entry page and read what the Area screen holds.
local function openArea(label)
    areas, searched, fishCalls, fishMin, fishMax = {}, {}, 0, nil, nil
    press(A, 10)
    waitFor(label .. ": area screen", 900, function()
        return findTask("Task_ShowAreaMarkers") and not fading()
    end)
    wait(60)
    local data = findTask("Task_ShowAreaMarkers") + 8
    local count, buffer = emu:read8(data), emu:read32(data + 4)
    local markers = {}
    for i = 0, count - 1 do
        -- struct Subsprite: s8 x, s8 y, shape/size/tile/priority
        local x, y = emu:read8(buffer + 4 * i), emu:read8(buffer + 4 * i + 1)
        markers[#markers + 1] = string.format("%d:%d", x < 128 and x or x - 256, y < 128 and y or y - 256)
    end
    return string.format("searched:%s|areas:%s|count:%d|markers:%s|fish_calls:%d|fish_min:%d|fish_max:%d",
        table.concat(searched, ","), table.concat(areas, ","), count, table.concat(markers, ","),
        fishCalls, fishMin or 0, fishMax or 0)
end

local function visit(entry)
    moveTo(entry.species)
    press(A, 10)
    waitFor(entry.name .. ": entry page", 900, entryPage)
    wait(90)
    log(entry.name .. "_first", openArea(entry.name))
    shot(entry.name .. "-area")
    press(B, 10) -- close the Area screen, back to the entry page
    waitFor(entry.name .. ": entry page again", 900, entryPage)
    wait(90)
    log(entry.name .. "_reopen", openArea(entry.name .. " reopen"))
    shot(entry.name .. "-area-reopened")
    press(A, 10) -- leave for the number list
    waitFor(entry.name .. ": number list", 900, function()
        return findTask("Task_DexScreen_NumericalOrder") and listReady()
    end)
    wait(60)
end

---------------------------------------------------------------------------
-- Scenario
---------------------------------------------------------------------------
local main = coroutine.create(function()
    wait(1)
    for i, byte in ipairs(CFG.stub) do emu:write8(STUB + i - 1, byte) end
    wait(700)
    for i = 1, 1500 do
        if isCb2("CB2_Overworld") then break end
        press(i % 6 == 0 and START or A, 20)
    end
    waitFor("overworld", 3000, function() return isCb2("CB2_Overworld") end)
    wait(180)
    for _, flag in ipairs(CFG.flags) do call("FlagSet", flag) end
    call("EnableNationalPokedex")
    for _, entry in ipairs(CFG.species) do
        call("GetSetPokedexFlag", entry.species, FLAG_SET_SEEN)
        call("GetSetPokedexFlag", entry.species, FLAG_SET_CAUGHT)
    end
    wait(120)
    watch()
    openDex()
    for _, entry in ipairs(CFG.species) do visit(entry) end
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
