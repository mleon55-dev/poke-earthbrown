-- The VBlank race. run.py splices this after lighting_test.lua and runs it on a
-- copy of the ROM where a chosen palette copy inside Compose waits for a real
-- VBlank (stall.s). Palette RAM is read by a breakpoint just after that
-- VBlank's transfer, so it holds what the screen is about to show.
--
-- Every case is measured before any verdict, so a build with the race reports
-- what each interrupt saw. Fixtures beyond those of lighting_test.lua: writing
-- sFieldShown = FALSE makes the next update arrive on the field, which shows
-- the period's tint at once, and colors are written straight into the faded
-- buffer.

local BUFFER_BYTES = 1024
local HOURS = {morning = 7, evening = 18, night = 22}

function PHASES.race()
    local R = CFG.race
    local seenAt = {} -- what the breakpoints captured since the last arm()
    local failures = {}
    local day -- the field's own colors, which the tints are made from

    local function expect(ok, message)
        if ok then
            check(true)
        else
            failures[#failures + 1] = message
        end
    end

    emu:setBreakpoint(function()
        local state = emu:read32(R.control + 4)
        if state == 1 and not seenAt.during then
            seenAt.during = screenColors()
            -- Either 1 KB buffer at the start of the lighting block may be the
            -- one being composed; keep both to see how far composition got.
            local block = lighting()
            seenAt.buffers = block ~= 0 and {colors(block), colors(block + BUFFER_BYTES)} or {}
        elseif state == 2 and not seenAt.after then
            seenAt.after = screenColors()
        end
    end, R.transfer)

    emu:setBreakpoint(function()
        if emu:read32(R.control + 4) == 2 and not seenAt.copied then
            seenAt.copied = screenColors()
            seenAt.copiedFaded = faded()
        end
    end, R.fadeCopy)

    local function arm(copies)
        seenAt = {}
        emu:write32(R.control + 4, 0)
        emu:write32(R.control, copies)
    end

    local function arrive() emu:write8(S.sFieldShown, 0) end

    local function awaitStall(name)
        waitFor("a VBlank inside composition, " .. name, 300, function() return seenAt.after ~= nil end)
        expect(seenAt.during ~= nil, name .. ": no VBlank transfer while composition was stalled")
    end

    local function count(predicate)
        local n = 0
        for i = 0, 511 do
            if predicate(i) then n = n + 1 end
        end
        return n
    end

    -- What the interrupt put on screen, against what was due (old) and what was
    -- still being composed (new).
    local function judge(name, old, new)
        local got = seenAt.during
        if not got then return end
        local wrong, first = differences(got, old)
        measure(name .. "_at_vblank", string.format(
            "%d/512 as due, %d black instead of a color, %d already new, %d other",
            512 - wrong,
            count(function(i) return got[i] == 0 and old[i] ~= 0 end),
            count(function(i) return got[i] == new[i] and new[i] ~= old[i] end),
            count(function(i) return got[i] ~= old[i] and got[i] ~= new[i] and got[i] ~= 0 end)))
        expect(wrong == 0, string.format("%s: VBlank showed %d wrong colors; %s", name, wrong, tostring(first)))
    end

    local function judgeAfter(name, new)
        if not seenAt.after then return end
        local wrong, first = differences(seenAt.after, new)
        measure(name .. "_after_composition", string.format("%d/512 of the new palette", 512 - wrong))
        expect(wrong == 0, string.format("%s: %d wrong colors after composition; %s", name, wrong, tostring(first)))
    end

    -- How much of the new palette was composed when the interrupt came. Only
    -- colors that neither the old copy nor the untinted source already held.
    local function judgeProgress(name, old, new, some)
        local function changes(i) return new[i] ~= old[i] and new[i] ~= day[i] end
        local total = count(changes)
        local done = 0
        for _, buffer in ipairs(seenAt.buffers or {}) do
            done = math.max(done, count(function(i) return changes(i) and buffer[i] == new[i] end))
        end
        measure(name .. "_composed_at_vblank", string.format("%d of %d changing colors", done, total))
        expect(total > 100 or not some, name .. ": the old and new palettes are too alike to tell apart")
        expect(done < total, name .. ": composition had already finished")
        expect((done > 0) == some, name .. ": composed " .. done .. " colors before the interrupt")
    end

    local function release()
        setTime(12, 0)
        arrive()
        waitFor("the lighting block to be freed", 120, function() return lighting() == 0 end)
        wait(4)
    end

    newGame()
    setTime(12, 0)
    warpTo(M.PALLET, 11, 9)
    wait(240) -- past the map name popup
    day = faded()
    check(count(function(i) return day[i] ~= 0 end) > 300, "the field palette is mostly black")

    -- First composition as the clock reaches night while standing: it starts
    -- untinted and blends, so the fallback and the first result are alike.
    for _, copies in ipairs({1, 9}) do
        local name = "first_at_boundary_copy" .. copies
        release()
        arm(copies)
        setTime(20, 0)
        awaitStall(name)
        judge(name, day, day)
        judgeAfter(name, day)
    end

    -- First composition with the night tint at once, so the fallback and the
    -- tinted palette differ.
    local night = expected(day, "night")
    for _, copies in ipairs({1, 9, 24}) do
        local name = "first_on_arrival_copy" .. copies
        release()
        arm(copies)
        setTime(22, 0)
        arrive()
        awaitStall(name)
        judge(name, day, night)
        judgeProgress(name, day, night, copies > 1)
        judgeAfter(name, night)
    end
    measure("lighting_heap_bytes", emu:read32(lighting() - 12)) -- its block header

    -- Later updates of every palette. Three tints in turn, so that colors left
    -- from the composition before last cannot pass for the new ones.
    wait(10)
    local from = "night"
    for _, step in ipairs({{"evening", 1}, {"morning", 9}, {"night", 20}, {"evening", 24}}) do
        local to, copies = step[1], step[2]
        local name = string.format("update_%s_to_%s_copy%d", from, to, copies)
        local old, new = expected(day, from), expected(day, to)
        sameColors(screenColors(), old, "before " .. name)
        arm(copies)
        setTime(HOURS[to], 0)
        arrive()
        awaitStall(name)
        judge(name, old, new)
        judgeProgress(name, old, new, copies > 1)
        judgeAfter(name, new)
        from = to
        wait(10)
    end

    -- Updates of a few palettes, as fades and weather make. Each one must also
    -- keep what the updates before it changed.
    setTime(22, 0)
    arrive()
    wait(10)
    local base = faded()
    local function recolor(palettes, salt)
        for _, palette in ipairs(palettes) do
            for i = 1, 15 do
                emu:write16(S.gPlttBufferFaded + 2 * (palette * 16 + i), (salt + 0x0C63 * i + 0x25 * palette) & 0x7FFF)
            end
        end
    end
    for _, step in ipairs({{{0, 20}, 2, 0x1234}, {{2, 18, 24}, 3, 0x4321}, {{0, 2}, 2, 0x2A55}}) do
        local palettes, copies, salt = step[1], step[2], step[3]
        local name = "partial_update_palettes_" .. table.concat(palettes, "_")
        local old = expected(faded(), "night")
        sameColors(screenColors(), old, "before " .. name)
        arm(copies)
        recolor(palettes, salt)
        local new = expected(faded(), "night")
        awaitStall(name)
        judge(name, old, new)
        judgeAfter(name, new)
        wait(10)
        expectLit("night", "settled, " .. name)
    end
    for _, palette in ipairs({5, 21, 14, 30, 5}) do
        recolor({palette}, frame & 0x7FFF)
        wait(3)
        expectLit("night", "after changing palette " .. palette .. " alone")
    end
    for i = 0, 511 do emu:write16(S.gPlttBufferFaded + 2 * i, base[i]) end
    wait(3)
    expectLit("night", "with the palettes put back")

    -- The immediate copy in BeginNormalPaletteFade, for a fade in from black.
    do
        local name = "fade_start"
        local old = expected(faded(), "night")
        arm(5)
        call("BeginNormalPaletteFade", 0xFFFFFFFF, 0, 16, 0, 0)
        awaitStall(name)
        local new = seenAt.copiedFaded and expected(seenAt.copiedFaded, "night")
        expect(new ~= nil, name .. ": the immediate copy was not seen")
        if new then
            judge(name, old, new)
            local wrong, first = differences(seenAt.copied, new)
            measure(name .. "_immediate_copy", string.format("%d/512 of the new palette", 512 - wrong))
            expect(wrong == 0, string.format("%s: immediate copy has %d wrong colors; %s", name, wrong, tostring(first)))
        end
        wait(90) -- the fade finishes
        expectLit("night", "after the fade in")
    end

    release()
    expectPlain("daylight after release")
    measure("cases_that_failed", #failures)

    check(#failures == 0, table.concat(failures, "; "))
end
