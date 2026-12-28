-- EarthBrown bedroom wall clock, autorun inside mGBA 0.11. run.py prepends a
-- CFG table (phase, options, symbols, constants, stub bytes, collision grid,
-- text names, log and shot folder).
--
-- New game, walking to the clock, every conversation, the clock screen, Continue
-- and the saves are driven with button input. The fixtures are:
--   * virtual RTC (CFG.opts.rtc): a breakpoint rewrites the bytes the game read
--     from the chip, just before it decodes them. Jobs without it use mGBA's own
--     RTC, or none.
--   * warps into the bedroom, and memory writes for the saved time at the
--     time-of-day boundaries and for the link flag.
--   * link setup, started from the bedroom instead of an attendant or screen:
--     the Colosseum attendant's script (with its save) for the cable, and the
--     wireless status screen's listen task for the adapter. mGBA has one console
--     and no adapter, so no partner answers and no radio traffic happens.
--   * a cable disconnect: the connection state and checksum error are written to
--     gLink, and the game's own error handling takes over.

local MAILBOX, STUB = 0x0203FC00, 0x0203FD00 -- unused top of EWRAM
local A, B, START, RIGHT, LEFT, UP, DOWN = 1, 2, 8, 16, 32, 64, 128
local DIRS = {
    {name = "up", key = UP, dx = 0, dy = -1},
    {name = "down", key = DOWN, dx = 0, dy = 1},
    {name = "left", key = LEFT, dx = -1, dy = 0},
    {name = "right", key = RIGHT, dx = 1, dy = 0},
}
local BY = {}
for _, d in ipairs(DIRS) do BY[d.name] = d end
local S, C, O = CFG.sym, CFG.const, CFG.opts

local CLOCK = 0x98 -- in SaveBlock2
local SIGNATURE, OFFSET_VALID, ON_RTC, CHECK_TIME = 0x4B43, 1, 2, 4
local UNSET, MORNING, DAYTIME, EVENING, NIGHT = 0, 1, 2, 3, 4
local STARTMENU_SAVE, QL_STATE_PLAYBACK = 4, 2
local DAY = 86400
local REG_IE, REG_SIOCNT, SERIAL_IRQ = 0x04000200, 0x04000128, 0x80
local LINK_STATE_HANDSHAKE, LINK_STATE_CONN_ESTABLISHED = 2, 4
local USING_SINGLE_BATTLE = 1

local out = assert(io.open(CFG.log, "w"))
local function log(key, value)
    out:write(key, "=", tostring(value), "\n")
    out:flush()
end

local frame = 0
local loadedAt -- the frame on which the clock took over the loaded save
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
local function sb2() return emu:read32(S.gSaveBlock2Ptr) end
local function s16(address)
    local v = emu:read16(address)
    return v >= 0x8000 and v - 0x10000 or v
end
local function pos() return s16(sb1()), s16(sb1() + 2) end
local function map() return emu:read8(sb1() + 4) + 256 * emu:read8(sb1() + 5) end
local function at() local x, y = pos() return string.format("%d,%d", x, y) end

local checks = 0
local function check(ok, message)
    checks = checks + 1
    if not ok then
        shot("failed")
        error(message)
    end
end

local function same(got, wanted, what)
    check(got == wanted, string.format("%s is %s, wanted %s", what, tostring(got), tostring(wanted)))
end

local function between(got, low, high, what)
    check(got >= low and got <= high, string.format("%s is %d, wanted %d to %d", what, got, low, high))
end

-- Polls every frame, so these do not count as checks.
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
-- The virtual RTC
---------------------------------------------------------------------------
-- seconds since 2000-01-01; it runs at one second per 60 frames unless frozen.
local rtc = O.rtc and {base = O.rtc.seconds, since = 0, frozen = O.rtc.frozen, fault = O.rtc.fault}
local reads, inits = 0, 0

local function rtcNow()
    if rtc.frozen then return rtc.base end
    return rtc.base + (frame - rtc.since) // 60
end

local function rtcSet(seconds, frozen, fault)
    rtc.base, rtc.since, rtc.frozen, rtc.fault = seconds, frame, frozen, fault
end

local function bcd(v) return (v // 10) * 16 + v % 10 end

local function dateOf(seconds)
    local days, rest = seconds // DAY, seconds % DAY
    local year = 0
    while true do
        local length = year % 4 == 0 and 366 or 365
        if days < length then break end
        days, year = days - length, year + 1
    end
    local months = {31, year % 4 == 0 and 29 or 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31}
    local month = 1
    while days >= months[month] do
        days, month = days - months[month], month + 1
    end
    return year, month, days + 1, rest // 3600, rest // 60 % 60, rest % 60
end

local function hookHardware()
    emu:setBreakpoint(function() reads = reads + 1 end, S.EarthBrownRtc_Read)
    emu:setBreakpoint(function()
        inits = inits + 1
        -- A reset returns the chip to 2000-01-01 and clears its fault.
        if rtc then rtcSet(0, rtc.frozen, nil) end
    end, S.EarthBrownRtc_Init)
    if not rtc then return end
    emu:setBreakpoint(function()
        local raw = emu:readRegister("r0")
        local year, month, day, hour, minute, second = dateOf(rtcNow())
        local bytes = {bcd(year), bcd(month), bcd(day), 0, bcd(hour), bcd(minute), bcd(second), 0x40}
        if rtc.fault == "month" then bytes[2] = 0x13 end
        if rtc.fault == "power" then bytes[8] = 0x80 end
        if rtc.fault == "missing" then bytes = {0, 0, 0, 0, 0, 0, 0, 0} end
        for i, byte in ipairs(bytes) do emu:write8(raw + i - 1, byte) end
    end, S.EarthBrownRtc_Decode)
end

---------------------------------------------------------------------------
-- What the save block holds
---------------------------------------------------------------------------
local function record()
    local p = sb2() + CLOCK
    return {sig = emu:read16(p), flags = emu:read16(p + 2), seconds = emu:read32(p + 4),
            offset = emu:read32(p + 8), last = emu:read32(p + 12)}
end

local function logRecord(name)
    local r = record()
    log(name, string.format("%d,%d,%d,%d,%d", r.sig, r.flags, r.seconds, r.offset, r.last))
end

local function isSet() return record().sig == SIGNATURE end

-- While set, every frame is checked for the saved time going backwards.
local watching
local function startWatching() watching = {last = record().seconds, drop = 0} end
local function watchFrame()
    if not watching then return end
    local seconds = record().seconds
    watching.drop = math.max(watching.drop, watching.last - seconds)
    watching.last = seconds
end

-- Values for the report. run.py prints them whether the job passes or not.
local function measure(key, value) log("m_" .. key, value) end
local function minuteOfDay(seconds) return seconds % DAY // 60 end
local function hm(h, m) return h * 60 + m end

local function checkUnset(what)
    local r = record()
    same(r.sig + r.flags + r.seconds + r.offset + r.last, 0, "clock record " .. what)
end

-- The saved time, plus the play since it was loaded.
local function resumed(seconds, saved, what)
    between(seconds - saved - (frame - loadedAt) // 60, -2, 2, what)
end

-- The saved time matches the chip: offset applied to the reading just taken.
local function checkOnRtc(what)
    local r = record()
    same(r.sig, SIGNATURE, "signature " .. what)
    same(r.flags & (OFFSET_VALID | ON_RTC), OFFSET_VALID | ON_RTC, "RTC flags " .. what)
    between((r.seconds - r.offset) % 0x100000000 - r.last, -1, 1, "time minus offset minus reading " .. what)
end

local function checkSoftware(what)
    same(record().flags & ON_RTC, 0, "on-RTC flag " .. what)
end

---------------------------------------------------------------------------
-- Watching the game
---------------------------------------------------------------------------
local seen, texts, yesNoOpen = {}, {}, false

local function watch()
    local function once(label, name)
        emu:setBreakpoint(function() seen[label] = true end, S[name])
    end
    once("continued", "CB2_ContinueSavedGame")
    if S.EarthBrownClock_OnContinue then
        emu:setBreakpoint(function() loadedAt = loadedAt or frame end, S.EarthBrownClock_OnContinue)
    end
    once("recap", "CB2_EnterFieldFromQuestLog")
    emu:setBreakpoint(function() yesNoOpen = true end, S.ScriptMenu_YesNo)
    emu:setBreakpoint(function()
        local name = CFG.text[emu:readRegister("r0")]
        if name then texts[#texts + 1] = name end
    end, S.ShowFieldMessage)
end

---------------------------------------------------------------------------
-- Field helpers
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

local function toOverworld()
    waitFor("overworld", 3000, function() return isCb2("CB2_Overworld") end)
    wait(180)
end

local function newGame()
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
        if seen.continued or seen.recap then break end
        press(A, 40)
    end
    check(seen.continued or seen.recap, "Continue never ran")
    for _ = 1, 12 do press(B, 60) end
    toOverworld()
    for _ = 1, 60 do
        wait(40)
        if idle() then break end
        press(B, 40)
    end
    settle()
end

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
    local grid = CFG.grid
    local sx, sy = pos()
    local queue, from = {{sx, sy}}, {[sx .. "," .. sy] = {}}
    local head = 1
    while queue[head] do
        local x, y = queue[head][1], queue[head][2]
        head = head + 1
        for _, d in ipairs(DIRS) do
            local nx, ny = x + d.dx, y + d.dy
            local key = nx .. "," .. ny
            if not from[key] and grid[ny + 1] and grid[ny + 1]:sub(nx + 1, nx + 1) == "." then
                from[key] = {x, y, d.name}
                queue[#queue + 1] = {nx, ny}
            end
        end
    end
    check(from[tx .. "," .. ty], "no path from " .. at())
    local steps, x, y = {}, tx, ty
    while x ~= sx or y ~= sy do
        local back = from[x .. "," .. y]
        table.insert(steps, 1, back[3])
        x, y = back[1], back[2]
    end
    return steps
end

-- Stand below the clock, facing it.
local function toClock()
    if at() ~= "7,2" then
        for _ = 1, 5 do
            for _, name in ipairs(path(7, 2)) do
                if not step(name) then break end
            end
            if at() == "7,2" then break end
        end
    end
    same(at(), "7,2", "position below the clock")
    emu:setKeys(UP)
    wait(12)
    emu:setKeys(0)
    wait(20)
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
    logRecord("saved")
    log("counter", emu:read32(S.gSaveCounter))
    wait(120)
end

---------------------------------------------------------------------------
-- The clock screen
---------------------------------------------------------------------------
local function task(name)
    for i = 0, 15 do
        local t = S.gTasks + 40 * i
        if emu:read8(t + 4) == 1 and emu:read32(t) == S[name] + 1 then return true end
    end
    return false
end

local function screen() return emu:read32(S.sClock) end
local function faceTime() return hm(emu:read8(screen() + 1), emu:read8(screen() + 2)) end

local function inScreen(taskName)
    waitFor(taskName, 600, function() return isCb2("CB2_WallClock") and task(taskName) end)
    wait(10)
end

local function backInRoom()
    waitFor("return to the field", 900, function() return isCb2("CB2_Overworld") end)
    wait(30)
    settle()
    same(at(), "7,2", "position after the clock")
end

-- Press A at the clock while it is unset and answer the question.
local function offered(answer)
    texts, yesNoOpen = {}, false
    press(A, 30)
    check(not idle(), "nothing answered at the clock")
    for _ = 1, 100 do
        if yesNoOpen then break end
        press(B, 40)
    end
    check(yesNoOpen, "no offer to set the clock")
    same(texts[#texts], "PalletTown_PlayersHouse_2F_Text_ClockNotSet", "line shown")
    wait(40)
    shot("offer")
    press(answer and A or B, 30)
end

local function declineOffer()
    offered(false)
    settle()
    checkUnset("after declining")
end

local function openToSet()
    offered(true)
    inScreen("Task_ClockSet")
end

local function openToView()
    check(isSet(), "clock is not set")
    press(A, 30)
    inScreen("Task_ClockView")
end

local function leaveView()
    press(B, 30)
    backInRoom()
end

-- Turn the face to h:m with single presses: minutes first, since they carry.
local function turnTo(h, m)
    local diff = (m - faceTime() % 60) % 60
    local key, count = RIGHT, diff
    if diff > 30 then key, count = LEFT, 60 - diff end
    for _ = 1, count do press(key, 5) end
    local hours = (h - faceTime() // 60) % 24
    key, count = UP, hours
    if hours > 12 then key, count = DOWN, 24 - hours end
    for _ = 1, count do press(key, 5) end
    same(faceTime(), hm(h, m), "time on the face")
end

local function askConfirm()
    press(A, 30)
    check(task("Task_ClockConfirm"), "no confirmation question")
end

local function answerNo()
    local shown = faceTime()
    press(B, 30)
    check(task("Task_ClockSet"), "No did not return to the hands")
    same(faceTime(), shown, "face after No")
end

local function answerYes()
    press(A, 30)
    backInRoom()
end

local function setClock(h, m)
    turnTo(h, m)
    askConfirm()
    answerYes()
end

local function adjust(h, m)
    openToView()
    press(A, 30)
    check(task("Task_ClockSet"), "Adjust did not open the hands")
    setClock(h, m)
end

local function getter()
    return call("EarthBrownClock_GetPeriod") & 0xFF
end

local function sameRecord(before, what)
    local r = record()
    same(r.sig, before.sig, "signature " .. what)
    same(r.flags, before.flags, "flags " .. what)
    same(r.offset, before.offset, "offset " .. what)
end

---------------------------------------------------------------------------
-- Phases
---------------------------------------------------------------------------
local PHASES = {}

local function start(new)
    if new then newGame() else continueGame() end
    toClock()
end

-- A new game: the clock can be looked at and left alone.
function PHASES.fresh()
    start(true)
    checkUnset("on a new game")
    same(getter(), UNSET, "period before setup")
    shot("room")
    declineOffer()
    openToSet()
    same(faceTime(), hm(10, 0), "face at first setup")
    shot("set")
    press(RIGHT, 5)
    same(faceTime(), hm(10, 1), "one press right")
    press(B, 30)
    backInRoom()
    checkUnset("after cancelling setup")
    wait(300)
    checkUnset("after waiting")
    same(reads, 0, "chip reads before setup")
    save()
end

-- Offered again after Continue; hold to run the hands; No, then Yes.
function PHASES.setup()
    start(false)
    checkUnset("after Continue")
    openToSet()
    emu:setKeys(RIGHT)
    wait(100)
    emu:setKeys(0)
    wait(5)
    between(faceTime() - hm(10, 0), 15, 80, "minutes run while held")
    emu:setKeys(LEFT)
    wait(100)
    emu:setKeys(0)
    wait(5)
    turnTo(23, 50)
    askConfirm()
    shot("confirm")
    answerNo()
    checkUnset("after No")
    askConfirm()
    answerYes()
    checkOnRtc("after setting")
    local r = record()
    between(r.seconds, hm(23, 50) * 60, hm(23, 50) * 60 + 5, "time set, on day 0")
    same(inits, 0, "chip resets")
    openToView()
    shot("view")
    leaveView()
    save()
end

-- The chip moved on 20 minutes while the console was off, over midnight.
function PHASES.elapsed()
    start(false)
    checkOnRtc("after Continue")
    local r = record()
    same(r.seconds // DAY, 1, "day after midnight")
    between(minuteOfDay(r.seconds), hm(0, 9), hm(0, 12), "minute of day after 20 minutes off")
    same(getter(), NIGHT, "period")
    openToView()
    shot("view-after-off")
    -- Adjust, change the hands, cancel: nothing changes.
    local before = record()
    press(A, 30)
    check(task("Task_ClockSet"), "Adjust did not open the hands")
    turnTo(3, 10)
    press(B, 30)
    check(task("Task_ClockView"), "Cancel did not return to the view")
    sameRecord(before, "after cancelling an adjustment")
    between(faceTime() - minuteOfDay(before.seconds), 0, 1, "face after cancelling")
    leaveView()
    sameRecord(before, "after leaving")
    save()
end

function PHASES.adjust()
    start(false)
    local before = record()
    adjust(7, 30)
    checkOnRtc("after adjusting")
    local r = record()
    check(r.offset ~= before.offset, "adjustment did not change the offset")
    between(r.seconds, DAY + hm(7, 30) * 60, DAY + hm(7, 30) * 60 + 5, "adjusted time, same day")
    same(getter(), MORNING, "period")
    same(inits, 0, "chip resets")
    save()
end

-- Start an adjustment, answer No, cancel, save.
function PHASES.cancel()
    start(false)
    local before = record()
    openToView()
    press(A, 30)
    turnTo(18, 5)
    askConfirm()
    answerNo()
    press(B, 30)
    check(task("Task_ClockView"), "Cancel did not return to the view")
    leaveView()
    sameRecord(before, "after a cancelled adjustment")
    save()
end

function PHASES.verify()
    start(false)
    checkOnRtc("after Continue")
    between(minuteOfDay(record().seconds), hm(7, 30), hm(7, 45), "adjusted time kept")
    same(record().flags & CHECK_TIME, 0, "check-time flag")
    save()
end

-- The chip was reset to 2000-01-01.
function PHASES.reset()
    local saved = O.saved
    start(false)
    local r = record()
    checkOnRtc("after a reset chip")
    resumed(r.seconds, saved, "time resumed after a reset")
    same(r.flags & CHECK_TIME, CHECK_TIME, "check-time flag")
    openToView()
    shot("view-check")
    leaveView()
    -- The new offset is followed from here on.
    rtcSet(rtcNow() + 3600, false, nil)
    wait(90)
    between(record().seconds - r.seconds, 3600, 3610, "an hour on the chip")
    same(inits, 0, "chip resets")
    save()
end

-- The chip returns nonsense.
function PHASES.invalid()
    local saved = O.saved
    start(false)
    checkSoftware("with a bad month")
    local r = record()
    same(r.flags & CHECK_TIME, CHECK_TIME, "check-time flag")
    resumed(r.seconds, saved, "time resumed, not the chip's")
    wait(1800)
    between(record().seconds - r.seconds, 30, 31, "seconds counted in 1800 frames")
    openToView()
    shot("view-software")
    leaveView()
    same(inits, 0, "chip resets")
    save()
end

-- The chip is good again, with the old offset intact.
function PHASES.restored()
    start(false)
    checkOnRtc("with a good chip again")
    local r = record()
    same(r.offset, O.offset, "offset")
    same(r.flags & CHECK_TIME, 0, "check-time flag")
    between(r.seconds - (r.offset + rtcNow()) % 0x100000000, -1, 1, "time follows the old offset")
    save()
end

-- The chip reports the same second for ever.
function PHASES.stopped()
    local saved = O.saved
    start(false)
    local r = record()
    between(r.seconds - saved, 0, 2, "time resumed with a stopped chip")
    wait(4200)
    checkSoftware("once stopped")
    local after = record()
    same(after.flags & (OFFSET_VALID | CHECK_TIME), CHECK_TIME, "offset dropped, check asked")
    resumed(after.seconds, saved, "time counted around the stopped chip")
    -- Setting a time on a stopped chip stays on the frame counter.
    adjust(12, 0)
    checkSoftware("after setting a stopped chip")
    local set = record()
    same(set.flags, 0, "flags")
    wait(1800)
    between(record().seconds - set.seconds, 30, 31, "seconds counted in 1800 frames")
    -- It starts again: the time shown carries on.
    local shown = record().seconds
    rtcSet(rtc.base + 5000, false, nil)
    wait(90)
    checkOnRtc("when the chip restarts")
    between(record().seconds - shown, 0, 5, "no jump when the chip restarts")
    save()
end

-- The chip lost power. Only setting the clock resets it.
function PHASES.power()
    local saved = O.saved
    start(false)
    checkSoftware("after a power failure")
    resumed(record().seconds, saved, "time resumed")
    wait(600)
    same(inits, 0, "chip resets before the player sets the clock")
    adjust(19, 59)
    same(inits, 1, "chip resets")
    checkOnRtc("after recovering the chip")
    same(record().flags & CHECK_TIME, 0, "check-time flag")
    same(getter(), EVENING, "period")
    wait(3900)
    same(getter(), NIGHT, "period after a minute")
    adjust(19, 0)
    same(inits, 1, "a healthy chip was not reset")
    save()
end

-- Source changes during play, a link session, and every boundary.
function PHASES.live()
    start(false)
    checkOnRtc("after Continue")
    local offset = record().offset

    rtcSet(rtcNow(), false, "missing")
    wait(600)
    checkSoftware("when the chip vanishes")
    local lost = record().seconds
    wait(600)
    between(record().seconds - lost, 10, 11, "seconds counted in 600 frames")
    rtcSet(rtcNow() + 100, false, nil)
    wait(90)
    checkOnRtc("when the chip returns")
    same(record().offset, offset, "offset")

    emu:write8(S.gReceivedRemoteLinkPlayers, 1)
    wait(2)
    local count, before = reads, record().seconds
    wait(600)
    local after = record().seconds
    same(reads, count, "chip reads while linked")
    emu:write8(S.gReceivedRemoteLinkPlayers, 0)
    between(after - before, 10, 11, "seconds counted while linked")
    wait(200) -- past the two seconds the port stays off after a link
    checkOnRtc("after the link")

    -- Each boundary from both sides, through the shared getter.
    local boundaries = {
        {0, 0, 0, NIGHT}, {4, 59, 59, NIGHT}, {5, 0, 0, MORNING}, {8, 59, 59, MORNING}, {9, 0, 0, DAYTIME},
        {16, 59, 59, DAYTIME}, {17, 0, 0, EVENING}, {19, 59, 59, EVENING}, {20, 0, 0, NIGHT}, {23, 59, 59, NIGHT},
    }
    emu:write8(S.gReceivedRemoteLinkPlayers, 1) -- hold the chip off while the time is written
    for _, b in ipairs(boundaries) do
        local t = DAY * 2 + b[1] * 3600 + b[2] * 60 + b[3]
        emu:write32(sb2() + CLOCK + 4, t)
        local period = getter()
        -- The frame counter may tick once during the call.
        emu:write32(sb2() + CLOCK + 4, t)
        same(period, b[4], string.format("period at %02d:%02d:%02d", b[1], b[2], b[3]))
    end
    emu:write8(S.gReceivedRemoteLinkPlayers, 0)
    wait(200)
    save()
end

-- A board with no RTC: set, play across a boundary, save.
function PHASES.softset()
    start(true)
    checkUnset("on a new game")
    openToSet()
    setClock(16, 59)
    local r = record()
    same(r.sig, SIGNATURE, "signature")
    same(r.flags, 0, "flags without a chip")
    between(r.seconds, hm(16, 59) * 60, hm(16, 59) * 60 + 2, "time set")
    same(getter(), DAYTIME, "period")
    wait(3700)
    same(getter(), EVENING, "period after a minute of play")
    same(inits, 1, "reset attempts on a board with no chip")
    openToView()
    shot("view-no-rtc")
    leaveView()
    save()
end

-- Resume from the saved time, adjust, cross midnight while playing.
function PHASES.softresume()
    local saved = O.saved
    start(false)
    resumed(record().seconds, saved, "time resumed from the save")
    checkSoftware("with no chip")
    local before = record().seconds
    wait(3600)
    between(record().seconds - before, 60, 61, "seconds counted in 3600 frames")
    adjust(23, 59)
    local day = record().seconds // DAY
    wait(3700)
    local r = record()
    same(r.seconds // DAY, day + 1, "day after midnight")
    between(minuteOfDay(r.seconds), 0, 1, "minute after midnight")
    same(getter(), NIGHT, "period after midnight")
    save()
end

function PHASES.softverify()
    local saved = O.saved
    start(false)
    resumed(record().seconds, saved, "time resumed from the save")
    save()
end

-- mGBA's own RTC, read through the real GPIO driver.
function PHASES.realset()
    start(true)
    openToSet()
    setClock(10, 0)
    checkOnRtc("with the emulator's RTC")
    same(inits, 0, "chip resets")
    openToView()
    shot("view-real-rtc")
    leaveView()
    save()
    log("wall", os.time())
end

function PHASES.realresume()
    start(false)
    checkOnRtc("after a power cycle")
    logRecord("loaded")
    log("wall", os.time())
    same(record().flags & CHECK_TIME, 0, "check-time flag")
    save()
end

-- An EarthBrown or FireRed save from before the clock, made by another build.
function PHASES.before()
    newGame()
    save()
end

function PHASES.upgrade()
    start(false)
    checkUnset("in an older save")
    same(getter(), UNSET, "period before setup")
    openToSet()
    setClock(18, 15)
    checkOnRtc("after first setup on an older save")
    same(getter(), EVENING, "period")
    save()
end

---------------------------------------------------------------------------
-- A chip that returns behind the counted time
---------------------------------------------------------------------------
local function usingRtc() return call("EarthBrownClock_IsUsingRtc") & 0xFF end

-- Lose the chip for a while, so the game counts frames from the last reading.
local function loseChip(frames)
    checkOnRtc("before the outage")
    rtcSet(rtcNow(), false, "missing")
    wait(frames)
    checkSoftware("with the chip gone")
    same(usingRtc(), 0, "RTC in use with the chip gone")
    local r = record()
    measure("last_good_reading", r.last)
    measure("shown_before_return_time", r.seconds)
    return r
end

-- Ten seconds on a chip in use: forward only, on the chip, offset unchanged.
local function runsOn(what)
    local before, count = record(), reads
    wait(600)
    local after = record()
    measure("shown_ten_seconds_later_time", after.seconds)
    between(after.seconds - before.seconds, 9, 11, "chip seconds counted " .. what)
    check(reads - count >= 10, "the chip is not being polled " .. what)
    checkOnRtc("ten seconds later " .. what)
    same(after.offset, before.offset, "offset on later ticks " .. what)
    same(watching.drop, 0, "seconds the time went back " .. what)
    same(usingRtc(), 1, "RTC in use " .. what)
end

-- The chip comes back only one second ahead of its last good reading.
function PHASES.slowrtc()
    start(false)
    wait(90)
    local lost = loseChip(1800)
    startWatching()
    rtcSet(lost.last + 1, false, nil)
    wait(90)
    local back = record()
    measure("shown_after_return_time", back.seconds)
    same(watching.drop, 0, "seconds the time went back when the slow chip returned")
    checkOnRtc("when the slow chip returns")
    between(back.seconds - lost.seconds, 0, 3, "seconds since the chip returned")
    check(back.offset ~= lost.offset, "no new offset")
    same(back.flags & CHECK_TIME, CHECK_TIME, "check-time flag")
    runsOn("after a slow return")
    save()
end

function PHASES.slowresume()
    local saved = O.saved
    start(false)
    checkOnRtc("after Continue")
    local r = record()
    measure("saved_time", saved)
    measure("shown_after_continue_time", r.seconds)
    between(r.seconds - saved, 55, 200, "seconds since the save, a minute on the chip")
    same(r.offset, O.offset, "offset")
    startWatching()
    runsOn("after Continue")
    save()
end

-- Save while the game is counting frames.
function PHASES.slowsave()
    start(false)
    wait(90)
    loseChip(1800)
    save()
end

-- Continue with the chip one second ahead of its last reading, behind the save.
function PHASES.slowload()
    local saved = O.saved
    start(false)
    local r = record()
    measure("saved_time", saved)
    measure("shown_after_continue_time", r.seconds)
    between(r.seconds - saved, 0, 30, "seconds since the save")
    checkOnRtc("after Continue")
    same(r.flags & CHECK_TIME, CHECK_TIME, "check-time flag")
    startWatching()
    rtcSet(rtc.base, false, nil)
    runsOn("after Continue")
    save()
end

-- Control: the chip comes back ahead of the time shown, so the old offset holds.
function PHASES.aheadrtc()
    start(false)
    wait(90)
    local lost = loseChip(1800)
    startWatching()
    rtcSet(lost.last + 100, false, nil)
    wait(90)
    local back = record()
    measure("shown_after_return_time", back.seconds)
    same(watching.drop, 0, "seconds the time went back")
    checkOnRtc("when the chip returns ahead")
    same(back.offset, lost.offset, "offset")
    between(back.seconds - lost.seconds, 65, 75, "seconds the outage added")
    same(back.flags & CHECK_TIME, 0, "check-time flag")
    runsOn("after a return ahead")
    save()
end

-- One second short is the chip's resolution, not lost time.
function PHASES.grain()
    start(false)
    wait(90)
    loseChip(600)
    startWatching()
    local shown = record().seconds
    waitFor("a counted second", 120, function() return record().seconds ~= shown end)
    local r = record()
    rtcSet((r.seconds - r.offset - 1) % 0x100000000, true, nil)
    wait(40)
    measure("shown_before_return_time", r.seconds)
    measure("shown_after_return_time", record().seconds)
    same(watching.drop, 0, "seconds the time went back")
    same(record().flags & (ON_RTC | CHECK_TIME), ON_RTC, "flags after a return one second short")
    rtcSet(rtc.base, false, nil)
    wait(300)
    checkOnRtc("five seconds later")
    same(watching.drop, 0, "seconds the time went back later")
    save()
end

---------------------------------------------------------------------------
-- Link setup, waiting, cancellation and disconnect
---------------------------------------------------------------------------
-- The reads made before the link opened. Set from the frame OpenLink runs.
local function onOpenLink()
    local link = {}
    emu:setBreakpoint(function() link.reads = link.reads or reads end, S.OpenLink)
    return link
end

-- Run the attendant's script up to the wait for a partner, with the port open.
local function openCable()
    local link = onOpenLink()
    local counter = emu:read32(S.gSaveCounter)
    emu:write16(S.gSpecialVar_0x8004, USING_SINGLE_BATTLE)
    call("ScriptContext_SetupScript", S.CableClub_EventScript_TryEnterColosseum)
    for _ = 1, 60 do -- the attendant saves the game first
        if link.reads then break end
        press(A, 40)
    end
    waitFor("the serial port", 900, function()
        return link.reads and emu:read8(S.gLink + 1) == LINK_STATE_HANDSHAKE
            and emu:read16(REG_IE) & SERIAL_IRQ ~= 0
    end)
    check(emu:read32(S.gSaveCounter) ~= counter, "the attendant did not save")
    logRecord("link_saved")
    return link
end

-- Stay in the waiting state for ten seconds: no chip access, time counted.
local function waitForPartner(link)
    local before = record().seconds
    for _ = 1, 600 do
        coroutine.yield()
        if emu:read8(S.gReceivedRemoteLinkPlayers) ~= 0 then check(false, "a partner appeared") end
    end
    same(emu:read16(REG_IE) & SERIAL_IRQ, SERIAL_IRQ, "serial interrupt while waiting")
    same(emu:read16(REG_SIOCNT) & 0x7000, 0x6000, "multi-player mode with interrupts")
    same(emu:read8(S.sLinkOpen), 1, "cable link open")
    measure("rtc_reads_while_waiting", reads - link.reads)
    measure("shown_at_port_open_time", before)
    measure("shown_after_waiting_time", record().seconds)
    same(reads - link.reads, 0, "chip reads since the link opened")
    between(record().seconds - before, 10, 11, "seconds counted while waiting")
end

-- Wait for polling to return, then check it did so without a rewind.
local function pollingResumes(link, closed)
    waitFor("polling to resume", 600, function() return reads > link.reads end)
    measure("frames_from_close_to_read", frame - closed.frame)
    wait(90)
    measure("shown_after_resume_time", record().seconds)
    same(watching.drop, 0, "seconds the time went back")
    checkOnRtc("after the link")
    same(usingRtc(), 1, "RTC in use after the link")
end

local function onCall(name)
    local seenAt = {}
    emu:setBreakpoint(function() seenAt.frame = seenAt.frame or frame end, S[name])
    return seenAt
end

-- Cancel with B while waiting for a partner.
function PHASES.cable()
    start(false)
    checkOnRtc("after Continue")
    wait(90)
    startWatching()
    local link = openCable()
    waitForPartner(link)
    -- The chip hardly moved meanwhile, so it is behind when polling returns.
    rtcSet(record().last + 1, false, nil)
    local closed = onCall("CloseLink")
    press(B, 30)
    waitFor("CloseLink", 300, function() return closed.frame end)
    same(emu:read8(S.sLinkOpen), 0, "cable link open after cancelling")
    pollingResumes(link, closed)
    for _ = 1, 6 do press(B, 40) end
    settle()
    measure("serial_irq_after_close", emu:read16(REG_IE) & SERIAL_IRQ)
    runsOn("after cancelling")
    save()
end

-- The connection drops with an error.
function PHASES.disconnect()
    start(false)
    checkOnRtc("after Continue")
    wait(90)
    startWatching()
    local link = openCable()
    waitForPartner(link)
    -- The clock screen's two ways to the chip: its refresh and a confirmed time.
    watching = nil -- a confirmed time may move the clock back
    call("EarthBrownClock_Refresh")
    call("EarthBrownClock_SetTime", 15, 30)
    wait(60)
    measure("rtc_reads_from_refresh_and_set", reads - link.reads)
    same(reads - link.reads, 0, "chip reads from a refresh and a confirmed time")
    same(inits, 0, "chip resets")
    same(record().flags, 0, "flags after a time confirmed with the port off limits")
    startWatching()
    rtcSet(record().last + 1, false, nil)
    local closed = onCall("CloseLink")
    emu:write8(S.gLink + 17, 1) -- badChecksum
    emu:write8(S.gLink + 1, LINK_STATE_CONN_ESTABLISHED)
    waitFor("the link error screen", 600, function() return isCb2("CB2_PrintErrorMessage") end)
    check(closed.frame, "the error did not close the link")
    pollingResumes(link, closed)
    between(minuteOfDay(record().seconds), hm(15, 30), hm(15, 31), "the confirmed time kept")
end

-- The wireless status screen's listen task, started and then stopped.
function PHASES.wireless()
    start(false)
    checkOnRtc("after Continue")
    wait(90)
    startWatching()
    local link = onOpenLink()
    local closed = onCall("LinkRfu_Shutdown")
    local listener = call("CreateTask_ListenToWireless") & 0xFF
    waitFor("wireless setup", 300, function() return link.reads end)
    local before = record().seconds
    wait(600)
    same(emu:read8(S.gWirelessCommType), 1, "wireless mode")
    same(emu:read8(S.gReceivedRemoteLinkPlayers), 0, "remote player data")
    check(not closed.frame, "the wireless setup ended by itself")
    shot("wireless-waiting")
    measure("rtc_reads_while_waiting", reads - link.reads)
    measure("shown_at_setup_time", before)
    measure("shown_after_waiting_time", record().seconds)
    same(reads - link.reads, 0, "chip reads since the link opened")
    between(record().seconds - before, 10, 11, "seconds counted while waiting")
    rtcSet(record().last + 1, false, nil)
    emu:write16(S.gTasks + 40 * listener + 38, 0xFF) -- data[15]: the screen's way to stop it
    waitFor("LinkRfu_Shutdown", 600, function() return closed.frame end)
    pollingResumes(link, closed)
    runsOn("after cancelling")
    save()
end

-- New Game over a save with a clock starts unset.
function PHASES.overwrite()
    wait(700)
    same(emu:read16(S.gSaveFileStatus), 1, "save load status")
    local menu = false
    emu:setBreakpoint(function() menu = true end, S.Task_HandleMenuInput)
    for _ = 1, 40 do
        if menu then break end
        press(A, 60)
    end
    check(menu, "no main menu")
    wait(60)
    same(isSet(), true, "the old save's clock at the main menu")
    press(DOWN, 30)
    newGame()
    toClock()
    checkUnset("on New Game over a save")
    declineOffer()
end

---------------------------------------------------------------------------
local routine = coroutine.create(function()
    if S.EarthBrownRtc_Read then hookHardware() end
    watch()
    if O.new then wait(700) end
    PHASES[CFG.phase]()
end)

local finished = false
callbacks:add("frame", function()
    if finished then return end
    frame = frame + 1
    local ok, message = coroutine.resume(routine)
    watchFrame()
    if not ok then
        finished = true
        log("error", message)
        logRecord("failed_record")
    elseif coroutine.status(routine) == "dead" then
        finished = true
        log("checks", checks)
        log("done", 1)
    end
end)
