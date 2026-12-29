-- EarthBrown time-of-day lighting, autorun inside mGBA 0.11. run.py splices
-- this into tests/clock/clock_test.lua, ahead of its runner, and uses that
-- file's helpers (new game, Continue, walking, saving, the virtual RTC).
--
-- What is read is palette RAM, the colors on screen, against the game's faded
-- and unfaded buffers. The fixtures are warps (the game's own warp fade), a
-- party Pokémon and a wild battle created by calling the game's routines, fades
-- and weather started the same way, and memory writes for the saved time.

local PLTT = 0x05000000
local M = CFG.map
local L = 512 -- the L button, which the clock test does not use
local PERIOD = {
    unset = {tint = {64, 64, 64}, glow = 0},
    morning = {tint = {64, 59, 55}, glow = 0},
    day = {tint = {64, 64, 64}, glow = 0},
    evening = {tint = {64, 49, 35}, glow = 0},
    night = {tint = {34, 38, 53}, glow = 16},
}
local TINT_OFFSET, GLOW_OFFSET = 3264, 3270 -- in struct Lighting
local FADE_FROM_BLACK, FADE_TO_BLACK, FADE_FROM_WHITE, FADE_TO_WHITE = 0, 1, 2, 3
local STARTMENU_OPTION, WEATHER_NONE, WEATHER_RAIN = 5, 0, 3

local function colors(base)
    local list = {}
    for i = 0, 511 do list[i] = emu:read16(base + 2 * i) end
    return list
end
local function screenColors() return colors(PLTT) end
local function faded() return colors(S.gPlttBufferFaded) end
local function unfaded() return colors(S.gPlttBufferUnfaded) end

local function rgb(c) return c & 31, (c >> 5) & 31, (c >> 10) & 31 end
local function lighting() return emu:read32(S.sLighting) end

local function isWindow(palette, index, pallet)
    if palette == 7 then return index >= 10 and index <= 12 end
    return pallet and palette == 9 and index >= 8 and index <= 10
end

-- Oak's lab glass belongs to the Pallet tileset, which Route 1 and Route 21
-- share (struct MapLayout's secondaryTileset is at 0x14).
local function onPallet() return emu:read32(emu:read32(S.gMapHeader) + 0x14) == S.gTileset_PalletTown end

-- What the screen should hold for a faded buffer, written out independently of
-- the game's code (no white fade in progress).
local function expected(source, name)
    local p, out, pallet = PERIOD[name], {}, onPallet()
    for i = 0, 511 do
        local palette, index, c = i // 16, i % 16, source[i]
        if palette >= 13 and palette < 16 then
            out[i] = c
        else
            local r, g, b = rgb(c)
            local luma = (r + 2 * g + b) // 4
            r = (r * p.tint[1] + 32) // 64
            g = (g * p.tint[2] + 32) // 64
            b = (b * p.tint[3] + 32) // 64
            if p.glow > 0 and isWindow(palette, index, pallet) then
                local n = p.glow
                r = (r * (16 - n) + math.min(31, luma * 5 // 4) * n) // 16
                g = (g * (16 - n) + luma * 9 // 8 * n) // 16
                b = (b * (16 - n) + luma * 5 // 8 * n) // 16
            end
            out[i] = r | (g << 5) | (b << 10)
        end
    end
    return out
end

local function differences(got, wanted)
    local count, first = 0, nil
    for i = 0, 511 do
        if got[i] ~= wanted[i] then
            count = count + 1
            first = first or string.format("palette %d color %d is %04x, wanted %04x", i // 16, i % 16, got[i], wanted[i])
        end
    end
    return count, first
end

local function sameColors(got, wanted, what)
    local count, first = differences(got, wanted)
    check(count == 0, string.format("%s: %d colors differ; %s", what, count, tostring(first)))
end

local function expectLit(name, what)
    wait(2)
    sameColors(screenColors(), expected(faded(), name), what)
end

local function expectPlain(what)
    wait(2)
    sameColors(screenColors(), faded(), what)
end

-- The saved time, written directly. The frame counter carries on from it.
local function setTime(h, m, s)
    local p = sb2() + CLOCK
    emu:write16(p, SIGNATURE)
    emu:write16(p + 2, 0)
    emu:write32(p + 4, DAY + h * 3600 + m * 60 + (s or 0))
end

local function tintNow()
    local p = lighting()
    if p == 0 then return {64, 64, 64} end
    return {emu:read8(p + TINT_OFFSET), emu:read8(p + TINT_OFFSET + 1), emu:read8(p + TINT_OFFSET + 2)}
end

local function hasTint(name)
    local now, wanted = tintNow(), PERIOD[name].tint
    return now[1] == wanted[1] and now[2] == wanted[2] and now[3] == wanted[3]
end

-- Wait for a change seen on the field to finish blending.
local function blended(name)
    local p = lighting()
    waitFor("the " .. name .. " tint", 600, function()
        local glow = lighting() == 0 and 0 or emu:read8(lighting() + GLOW_OFFSET)
        return hasTint(name) and glow == PERIOD[name].glow
    end)
    wait(4)
end

---------------------------------------------------------------------------
-- Every frame on an outdoor map at night, no color may be brighter than night
-- allows: a single daylight frame fails.
local nightOnly
local baseWatchFrame = watchFrame
watchFrame = function()
    baseWatchFrame()
    if not nightOnly or not isCb2("CB2_Overworld") or emu:read8(S.gMapHeader + 0x17) == 8 then return end
    -- With the VBlank callback off (gMain + 0x0C), the Help screen owns palette RAM.
    if emu:read32(S.gMain + 0x0C) == 0 then return end
    -- A map connection renames the map before the next colors reach the screen,
    -- so Oak's lab glass may stay lit for a few frames after leaving.
    if onPallet() then nightOnly.palletFrame = frame end
    local pallet = frame - nightOnly.palletFrame <= 4
    if pallet and not onPallet() and rgb(emu:read16(PLTT + 2 * (9 * 16 + 8))) > 17 then
        nightOnly.late = nightOnly.late + 1
    end
    nightOnly.frames = nightOnly.frames + 1
    for i = 0, 511 do
        local palette, index = i // 16, i % 16
        if not (palette >= 13 and palette < 16) and not isWindow(palette, index, pallet) then
            local r, g, b = rgb(emu:read16(PLTT + 2 * i))
            if r > 17 or g > 18 or b > 26 then
                nightOnly.bad = nightOnly.bad
                    or string.format("frame %d: palette %d color %d is %d,%d,%d", frame, palette, index, r, g, b)
            end
        end
    end
end

local function startNightWatch() nightOnly = {frames = 0, late = 0, palletFrame = -100} end
local function endNightWatch(what)
    check(not nightOnly.bad, "daylight colors " .. what .. ": " .. tostring(nightOnly.bad))
    measure("night_frames_watched_" .. what:gsub(" ", "_"), nightOnly.frames)
    if nightOnly.late > 0 then measure("lab_glass_lit_frames_after_leaving_" .. what:gsub(" ", "_"), nightOnly.late) end
    nightOnly = nil
end

---------------------------------------------------------------------------
local function warpTo(destination, x, y)
    call("SetWarpDestination", destination % 256, destination // 256, 0xFFFFFFFF, x, y)
    call("DoWarp")
    waitFor("warp", 1200, function() return map() == destination end)
    settle()
    wait(60) -- the map name popup
end

local function walk(direction, count)
    for _ = 1, count do check(step(direction), "could not step " .. direction .. " at " .. at()) end
    settle()
end

local function face(direction)
    emu:setKeys(BY[direction].key)
    wait(4)
    emu:setKeys(0)
    wait(20)
end

-- A new game, then out to a town. Periods are set by writing the saved time.
local function outside(x, y)
    newGame()
    warpTo(M.PALLET, x, y)
end

-- The unset clock is daylight, with nothing allocated.
function PHASES.unset()
    outside(11, 9)
    checkUnset("on a new game")
    same(lighting(), 0, "lighting buffer with no clock")
    expectPlain("outdoors with no clock")
    sameColors(faded(), unfaded(), "faded and unfaded on an idle field")
    shot("unset")
end

-- Four periods of one scene, both sides of each boundary, and midnight.
function PHASES.periods()
    newGame()
    setTime(12, 0)
    warpTo(M.PALLET, 11, 9)
    wait(240) -- past the map name popup, for the screenshot
    local daylight = faded()
    sameColors(daylight, unfaded(), "faded and unfaded on an idle field")
    expectPlain("day")
    same(lighting(), 0, "lighting buffer by day")
    shot("pallet-day")

    local boundaries = {
        {4, 59, 0, "night"}, {5, 0, 0, "morning"}, {8, 59, 0, "morning"}, {9, 0, 0, "day"},
        {16, 59, 0, "day"}, {17, 0, 0, "evening"}, {19, 59, 0, "evening"}, {20, 0, 0, "night"},
        {23, 59, 0, "night"}, {0, 0, 0, "night"},
    }
    for _, b in ipairs(boundaries) do
        local what = string.format("at %02d:%02d", b[1], b[2])
        setTime(b[1], b[2], b[3])
        blended(b[4])
        same(minuteOfDay(record().seconds), hm(b[1], b[2]), "minute " .. what)
        expectLit(b[4], what)
        sameColors(faded(), daylight, "the game's own palettes " .. what)
        sameColors(unfaded(), daylight, "the unfaded palettes " .. what)
    end

    for _, shown in ipairs({{"morning", 7}, {"evening", 18}, {"night", 22}}) do
        setTime(shown[2], 0)
        blended(shown[1])
        expectLit(shown[1], shown[1])
        shot("pallet-" .. shown[1])
    end

    -- Midnight passes while standing still, on the game's own frame counter.
    setTime(23, 59, 55)
    local day = record().seconds // DAY
    startNightWatch()
    wait(900)
    same(record().seconds // DAY, day + 1, "day after midnight")
    expectLit("night", "after midnight")
    endNightWatch("over midnight")

    -- Repeated refreshes do not build up.
    local night = screenColors()
    for _ = 1, 40 do call("EarthBrownLighting_Recompose") end
    wait(600)
    sameColors(screenColors(), night, "night after many refreshes")

    setTime(12, 0)
    blended("day")
    same(lighting(), 0, "lighting buffer back in daylight")
    expectPlain("day again")
    sameColors(screenColors(), daylight, "restored daylight")
end

-- A boundary crossed while standing still, by running the clock.
function PHASES.standing()
    newGame()
    setTime(12, 0)
    warpTo(M.PALLET, 11, 9)
    local still = at()
    for _, b in ipairs({
        {4, 59, "night", "morning"}, {8, 59, "morning", "day"},
        {16, 59, "day", "evening"}, {19, 59, "evening", "night"},
    }) do
        setTime(b[1], b[2], 57)
        blended(b[3])
        same(minuteOfDay(record().seconds), hm(b[1], b[2]), "minute before the boundary")
        local from, to = PERIOD[b[3]].tint, PERIOD[b[4]].tint
        local last, steps, started = from, 0, frame
        waitFor("the change to " .. b[4], 900, function()
            local now = tintNow()
            local moved = false
            for i = 1, 3 do
                local low, high = math.min(last[i], to[i]), math.max(last[i], to[i])
                if now[i] < low or now[i] > high or math.abs(now[i] - last[i]) > 1 then
                    check(false, "tint jumped from " .. last[i] .. " to " .. now[i] .. " into " .. b[4])
                end
                moved = moved or now[i] ~= last[i]
            end
            if moved then
                steps = steps + 1
                last = now
            end
            return hasTint(b[4])
        end)
        measure("steps_into_" .. b[4], steps)
        check(steps > 1, "no gradual change into " .. b[4])
        blended(b[4])
        expectLit(b[4], "after crossing into " .. b[4])
        same(at(), still, "position")
    end
    same(sb2() ~= 0 and record().flags or -1, 0, "clock flags: frame counter in use")
end

-- A change due during a fade waits for the fade to end.
function PHASES.fades()
    newGame()
    setTime(18, 0)
    warpTo(M.PALLET, 11, 9)
    blended("evening")
    call("FadeScreen", FADE_TO_BLACK, 8)
    setTime(20, 0)
    local held = 0
    for _ = 1, 600 do
        if emu:read16(S.gPaletteFade + 6) >> 15 == 0 then break end
        check(hasTint("evening") or emu:read16(S.gPaletteFade + 6) >> 15 == 0, "tint moved during a fade")
        held = held + 1
        coroutine.yield()
    end
    check(held > 60, "the fade was too short to test")
    measure("frames_held_by_fade", held)
    call("FadeScreen", FADE_FROM_BLACK, 0)
    blended("night")
    expectLit("night", "after the fade")

    -- A white fade stays white, and comes back to night.
    call("FadeScreen", FADE_TO_WHITE, 0)
    wait(60)
    local white = screenColors()
    for i = 0, 13 * 16 - 1 do
        if white[i] ~= 0x7FFF then check(false, string.format("color %d of a white fade is %04x", i, white[i])) end
    end
    call("FadeScreen", FADE_FROM_WHITE, 0)
    wait(60)
    expectLit("night", "after a white fade")

    -- Rain: the weather's own darkening stays underneath the tint.
    local clear = faded()
    call("SetWeather", WEATHER_RAIN)
    wait(600)
    check(differences(faded(), clear) > 20, "rain did not change the palettes")
    expectLit("night", "night in the rain")
    shot("pallet-night-rain")
    setTime(12, 0)
    blended("day")
    expectPlain("day in the rain")
    setTime(22, 0)
    blended("night")
    expectLit("night", "night returning in the rain")
    startNightWatch()
    walk("left", 2)
    walk("right", 2)
    endNightWatch("walking in rain")
    call("SetWeather", WEATHER_NONE)
    wait(900)
    expectLit("night", "night after the rain")
    sameColors(faded(), clear, "palettes after the rain")
end

local function chooseStartMenu(item)
    press(START, 40)
    for _ = 1, 10 do
        if emu:read8(S.sStartMenuOrder + emu:read8(S.sStartMenuCursorPos)) == item then
            press(A, 30)
            return
        end
        press(DOWN, 15)
    end
    check(false, "not in the Start menu: " .. item)
end

-- Map changes, indoors and back, a menu, dialogue and a battle, all at night.
function PHASES.trips()
    newGame()
    setTime(21, 0)
    startNightWatch()

    -- Walking across a map connection.
    warpTo(M.VIRIDIAN, 23, 37)
    expectLit("night", "Viridian City")
    walk("down", 4)
    same(map(), M.ROUTE1, "map across the connection")
    wait(60)
    expectLit("night", "Route 1")
    walk("up", 4)
    same(map(), M.VIRIDIAN, "map back across the connection")
    wait(60)
    expectLit("night", "back in Viridian City")

    -- A sign: the window palettes are untouched.
    warpTo(M.PALLET, 9, 12)
    face("up")
    press(A, 90)
    check(not idle(), "no sign to read")
    expectLit("night", "reading a sign")
    local shown, buffer = screenColors(), faded()
    for i = 13 * 16, 16 * 16 - 1 do
        if shown[i] ~= buffer[i] then check(false, "dialogue color " .. i .. " was tinted") end
    end
    shot("pallet-night-sign")
    for _ = 1, 10 do
        if idle() then break end
        press(B, 30)
    end
    settle()

    -- Into the house by its door, and out again.
    warpTo(M.PALLET, 6, 9)
    walk("up", 1)
    step("up")
    waitFor("the house", 900, function() return map() == M.HOUSE end)
    settle()
    same(lighting(), 0, "lighting buffer indoors")
    expectPlain("indoors at night")
    sameColors(faded(), unfaded(), "indoor palettes")
    shot("indoors-night")
    step("down")
    waitFor("outside again", 900, function() return map() == M.PALLET end)
    settle()
    expectLit("night", "out of the house")

    -- A full-screen menu and back.
    chooseStartMenu(STARTMENU_OPTION)
    waitFor("the option screen", 600, function() return not isCb2("CB2_Overworld") end)
    wait(90)
    same(lighting(), 0, "lighting buffer in a menu")
    expectPlain("the option screen")
    shot("menu")
    press(B, 30)
    waitFor("the field", 900, function() return isCb2("CB2_Overworld") end)
    wait(60)
    expectLit("night", "back from the menu, Start menu open")
    press(B, 30)
    settle()
    expectLit("night", "back from the menu")

    -- The Help screen (L) takes over the display, then gives the field back.
    local function helpShown() return emu:read16(0x04000000) == 0x0100 end -- BG0 only
    press(L, 120)
    check(helpShown(), "the Help screen did not open")
    shot("help")
    press(A, 60) -- past the first-time welcome page
    for _ = 1, 10 do
        if not helpShown() then break end
        press(B, 40)
    end
    check(not helpShown(), "the Help screen did not close")
    wait(60)
    expectLit("night", "back from the Help screen")

    -- A wild battle and back.
    call("ScriptGiveMon", 7, 50, 0, 0, 0, 0)
    call("CreateScriptedWildMon", 16, 3, 0)
    call("StartScriptedWildBattle")
    waitFor("the battle", 1200, function() return isCb2("BattleMainCB2") end)
    for _ = 1, 25 do press(B, 40) end
    same(lighting(), 0, "lighting buffer in battle")
    expectPlain("in battle")
    shot("battle")
    for _ = 1, 40 do
        if isCb2("CB2_Overworld") then break end
        press(RIGHT, 6)
        press(DOWN, 6)
        press(A, 40)
        press(B, 40)
    end
    waitFor("the field after battle", 900, function() return isCb2("CB2_Overworld") end)
    settle()
    expectLit("night", "back from battle")
    endNightWatch("over map changes, a menu and a battle")

    -- The period moved on while indoors: shown at once on the way out.
    setTime(19, 0)
    warpTo(M.HOUSE, 5, 7)
    setTime(21, 0)
    warpTo(M.PALLET, 6, 9)
    same(hasTint("night"), true, "night on leaving")
    expectLit("night", "warped out into night")
    setTime(12, 0)
    warpTo(M.HOUSE, 5, 7)
    warpTo(M.PALLET, 6, 9)
    expectPlain("warped out into day")
    sameColors(faded(), unfaded(), "daylight palettes after it all")
end

-- Lit windows beside ponds and a Mart roof, which must not light, and the
-- windows of Oak's lab, which have a palette of their own.
local function windowTiles()
    local count = {window = 0, glass = 0, lab = 0}
    for _, name in ipairs({"gBGTilemapBuffers1", "gBGTilemapBuffers2", "gBGTilemapBuffers3"}) do
        local base = emu:read32(S[name])
        for i = 0, 1023 do
            local palette = emu:read16(base + 2 * i) >> 12
            if palette == 7 then count.window = count.window + 1 end
            if palette == 3 then count.glass = count.glass + 1 end
            if palette == 9 then count.lab = count.lab + 1 end
        end
    end
    return count
end

local function glassChecks(what, lab)
    local shown, buffer = screenColors(), faded()
    for i = 10, 12 do
        same(buffer[7 * 16 + i], buffer[3 * 16 + i], "window color copied, " .. what)
        local r, g, b = rgb(shown[lab and 9 * 16 + i - 2 or 7 * 16 + i])
        check(r > b and g > b, "window glass is not warm " .. what)
        r, g, b = rgb(shown[3 * 16 + i])
        check(b > r and b > g, "water and roof blue is not cool " .. what)
    end
end

function PHASES.windows()
    newGame()
    setTime(12, 0)
    for _, scene in ipairs({{"viridian", M.VIRIDIAN, 30, 21}, {"pallet-lab", M.PALLET, 16, 15},
                            {"fuchsia", M.FUCHSIA, 27, 33}}) do
        setTime(12, 0)
        warpTo(scene[2], scene[3], scene[4])
        local tiles = windowTiles()
        measure(scene[1]:gsub("-", "_") .. "_window_tiles", tiles.window)
        measure(scene[1]:gsub("-", "_") .. "_other_glass_tiles", tiles.glass)
        local lab = scene[1] == "pallet-lab"
        check((lab and tiles.lab or tiles.window) > 0 and tiles.glass > 0, "scene lacks windows or water: " .. scene[1])
        expectPlain(scene[1] .. " by day")
        shot(scene[1] .. "-day")
        setTime(18, 0)
        blended("evening")
        expectLit("evening", scene[1] .. " in the evening")
        setTime(22, 0)
        blended("night")
        expectLit("night", scene[1] .. " at night")
        glassChecks(scene[1], lab)
        shot(scene[1] .. "-night")
    end
    check(windowTiles().window > 0, "windows lost")
end

function PHASES.forest()
    newGame()
    setTime(12, 0)
    warpTo(M.FOREST, 29, 58)
    wait(300)
    expectPlain("forest by day")
    shot("forest-day")
    setTime(22, 0)
    blended("night")
    expectLit("night", "forest at night")
    shot("forest-night")
end

function PHASES.save()
    newGame()
    setTime(21, 0)
    warpTo(M.PALLET, 11, 9)
    expectLit("night", "before saving")
    shot("before-save")
    save()
end

function PHASES.reload()
    startNightWatch()
    continueGame()
    measure("quest_log_recap_played", seen.recap and 1 or 0)
    same(map(), M.PALLET, "map after Continue")
    blended("night")
    expectLit("night", "after Continue")
    endNightWatch("on Continue")
    shot("after-reload")
    same(emu:read16(S.gPlttBufferUnfaded + 2 * (7 * 16 + 10)), emu:read16(S.gPlttBufferUnfaded + 2 * (3 * 16 + 10)),
         "window palette after Continue")
    setTime(12, 0)
    blended("day")
    expectPlain("day after Continue")
    sameColors(faded(), unfaded(), "daylight after Continue")
end

-- The chip drives the change while the player stands still.
function PHASES.chip()
    newGame()
    setTime(19, 59, 0)
    warpTo(M.PALLET, 11, 9)
    wait(90) -- the game takes its offset from the chip
    checkOnRtc("on the virtual chip")
    blended("evening")
    rtcSet(rtcNow() + 120, false, nil)
    blended("night")
    checkOnRtc("after the chip moved on")
    expectLit("night", "driven by the chip")
end

-- With no room on the heap the field stays in daylight colors, and the tint
-- arrives once there is room. A failed Alloc stops the game, so the heap is
-- filled with allocations that fit: each takes the largest free block.
function PHASES.heapfull()
    local function largestFree()
        local block, largest = S.gHeap, 0
        repeat
            if emu:read16(block) == 0 then largest = math.max(largest, emu:read32(block + 4)) end
            block = emu:read32(block + 12)
        until block == S.gHeap
        return largest
    end

    newGame()
    setTime(12, 0)
    warpTo(M.PALLET, 11, 9)
    wait(240) -- past the map name popup
    local blocks = {}
    while largestFree() >= 0x200 and #blocks < 40 do
        blocks[#blocks + 1] = call("Alloc", largestFree())
    end
    measure("heap_blocks_taken", #blocks)
    check(largestFree() < 0x200, "the heap did not fill")

    setTime(22, 0)
    wait(120)
    same(lighting(), 0, "lighting block with a full heap")
    expectPlain("night with a full heap")
    check(isCb2("CB2_Overworld"), "the game did not carry on with a full heap")

    for _, block in ipairs(blocks) do call("Free", block) end
    wait(240)
    expectLit("night", "once the heap has room")
    -- The block's size, from its header: what a tint costs while it shows.
    measure("lighting_heap_bytes", emu:read32(lighting() - 12))
    setTime(12, 0)
    blended("day")
    same(lighting(), 0, "lighting block after release")
    expectPlain("daylight after release")
end

-- Main loop passes per 600 frames: a missed frame shows as fewer.
function PHASES.pace()
    local passes = 0
    newGame()
    setTime(12, 0)
    warpTo(M.PALLET, 11, 9)
    emu:setBreakpoint(function() passes = passes + 1 end, S.EarthBrownLighting_Update)
    local function count(what)
        local before = passes
        for _ = 1, 6 do
            walk("left", 1)
            walk("right", 1)
        end
        local start, first = frame, passes
        wait(600)
        measure("passes_in_600_frames_" .. what, passes - first)
        between(passes - first, 598, 601, "main loop passes, " .. what)
    end
    count("day")
    setTime(22, 0)
    blended("night")
    count("night")
    call("SetWeather", WEATHER_RAIN)
    wait(600)
    count("night_rain")
    local first = passes
    call("FadeScreen", FADE_TO_BLACK, 0)
    wait(120)
    call("FadeScreen", FADE_FROM_BLACK, 0)
    wait(180)
    between(passes - first, 295, 303, "main loop passes over two fades")
    measure("passes_in_300_frames_of_fades", passes - first)
end
