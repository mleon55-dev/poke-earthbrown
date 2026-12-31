-- Party reorder buffer test, autorun inside mGBA 0.11. run.py prepends a CFG
-- table (rom kind, symbols, stub bytes, log and save folder).
-- Only setup (new game, party) calls game functions. The start menu and party
-- menu are driven with button presses.
--
-- The script records heap use and checks navigation and party order. run.py
-- judges the memory results, so a leaking ROM still gets every swap measured.

local MAILBOX, STUB = 0x0203FD80, 0x0203FD00 -- unused top of EWRAM
local A, B, START, DOWN = 1, 2, 8, 128
local S = CFG.sym

local RATTATA, PIDGEY, CATERPIE, FLAG_SYS_POKEMON_GET = 19, 16, 10, 0x828
local PARTY_COUNT, MON_SIZE = 3, 100
local TASK_SIZE, NUM_TASKS = 40, 16
local DMA_REQUESTS, DMA_REQUEST_SIZE = 128, 16
local ACTION_CHOOSE_MON, ACTION_SWITCH, ACTION_SWITCHING = 0, 8, 9
local SLOT_CANCEL = 7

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

---------------------------------------------------------------------------
-- Observed state
---------------------------------------------------------------------------
local function findTask(name)
    for i = 0, NUM_TASKS - 1 do
        local task = S.gTasks + TASK_SIZE * i
        if emu:read8(task + 4) == 1 and emu:read32(task) == S[name] + 1 then return task end
    end
end

local function cursor() return emu:read8(S.gPartyMenu + 9) end
local function destination() return emu:read8(S.gPartyMenu + 10) end
local function action() return emu:read8(S.gPartyMenu + 11) end

-- Heap bytes and blocks in use.
local function heap()
    local block, used, live, count = S.gHeap, 0, 0, 0
    repeat
        check(emu:read16(block + 2) == 0xA3A3, "heap block header is corrupt")
        if emu:read16(block) ~= 0 then
            used = used + emu:read32(block + 4)
            live = live + 1
        end
        count = count + 1
        check(count < 1000, "heap list does not close")
        block = emu:read32(block + 12)
    until block == S.gHeap
    return used, live
end

local function dmaPending()
    local pending = 0
    for i = 0, DMA_REQUESTS - 1 do
        if emu:read16(S.gDma3Requests + DMA_REQUEST_SIZE * i + 8) ~= 0 then pending = pending + 1 end
    end
    return pending
end

local function partyInput()
    return isCb2("CB2_UpdatePartyMenu") and findTask("Task_HandleChooseMonInput")
end

local function chooseIdle() return partyInput() and action() == ACTION_CHOOSE_MON and dmaPending() == 0 end

local function fieldIdle()
    return isCb2("CB2_Overworld") and emu:read8(S.sLockFieldControls) == 0
        and not findTask("Task_StartMenuHandleInput") and dmaPending() == 0
end

-- The whole 100-byte record of each party slot, so an order check also
-- catches a partly copied or altered Pokemon.
local function party()
    local mons = {}
    for slot = 0, PARTY_COUNT - 1 do mons[slot] = emu:readRange(S.gPlayerParty + MON_SIZE * slot, MON_SIZE) end
    return mons
end

local original, expected -- expected[slot] = index into original

local function checkOrder(label)
    check(emu:read8(S.gPlayerPartyCount) == PARTY_COUNT, label .. ": party count changed")
    local now = party()
    local order = {}
    for slot = 0, PARTY_COUNT - 1 do
        check(now[slot] == original[expected[slot]], label .. ": wrong Pokemon in slot " .. slot)
        order[#order + 1] = expected[slot]
    end
    return table.concat(order)
end

---------------------------------------------------------------------------
-- Probes on the two animation buffers
---------------------------------------------------------------------------
-- A buffer is live while the switch task runs (action SWITCHING).
local releases, dmaRequests, dmaFromBuffer, releaseInspected = 0, 0, 0, 0

local function slotBuffers()
    return emu:read32(S.sSlot1TilemapBuffer), emu:read32(S.sSlot2TilemapBuffer)
end

local function overlap(src, size, buffer)
    if buffer == 0 then return 0 end
    local length = emu:read32(buffer - 12) -- MemBlock.size precedes the data
    return math.max(0, math.min(src + size, buffer + length) - math.max(src, buffer))
end

local function watchBuffers()
    -- No graphics transfer may ever be queued from either buffer.
    emu:setBreakpoint(function()
        if action() ~= ACTION_SWITCHING then return end
        local src, size = emu:readRegister("r0"), emu:readRegister("r2") & 0xFFFF
        local first, second = slotBuffers()
        dmaRequests = dmaRequests + 1
        dmaFromBuffer = dmaFromBuffer + overlap(src, size, first) + overlap(src, size, second)
    end, S.RequestDma3Copy)
    -- At release, nothing already pending may read from the buffer.
    emu:setBreakpoint(function()
        if action() ~= ACTION_SWITCHING then return end
        local pointer = emu:readRegister("r0")
        local first, second = slotBuffers()
        if pointer ~= first and pointer ~= second then return end
        releases = releases + 1
        for i = 0, DMA_REQUESTS - 1 do
            local request = S.gDma3Requests + DMA_REQUEST_SIZE * i
            local size = emu:read16(request + 8)
            if size ~= 0 then dmaFromBuffer = dmaFromBuffer + overlap(emu:read32(request), size, pointer) end
        end
        releaseInspected = releaseInspected + 1
    end, S.Free)
end

---------------------------------------------------------------------------
-- Menu navigation
---------------------------------------------------------------------------
local function openParty(label)
    check(fieldIdle(), label .. ": not idle in the field")
    press(START, 40)
    check(findTask("Task_StartMenuHandleInput"), label .. ": start menu did not open")
    press(A, 10) -- POKeMON is the only entry before BAG without a Pokedex
    waitFor("party menu", 900, chooseIdle)
    wait(90)
end

local function closeParty(label)
    press(B, 10)
    waitFor("start menu", 900, function()
        return isCb2("CB2_Overworld") and findTask("Task_StartMenuHandleInput")
    end)
    wait(60)
    press(B, 30)
    waitFor(label, 900, fieldIdle)
    wait(90)
end

local function moveTo(slot, where)
    for _ = 1, 10 do
        if where() == slot then return end
        press(DOWN)
    end
    error("cursor never reached slot " .. slot)
end

-- Pick SWITCH for a slot, leaving the menu at "Move to where?".
local function startSwitch(slot)
    moveTo(slot, cursor)
    press(A, 30)
    check(findTask("Task_HandleSelectionMenuInput"), "action menu did not open")
    press(DOWN) -- SUMMARY, SWITCH, ITEM, CANCEL
    press(A, 30)
    check(partyInput() and action() == ACTION_SWITCH, "not asking where to move")
end

local function settle(cursorSlot)
    waitFor("party menu idle", 900, chooseIdle)
    wait(90)
    check(cursor() == cursorSlot, "cursor is on " .. cursor() .. ", wanted " .. cursorSlot)
end

local swaps, cancels = 0, 0

local function swap(from, to)
    swaps = swaps + 1
    local label = "swap" .. swaps
    startSwitch(from)
    moveTo(to, destination)
    local count, freed = dmaRequests, releases
    press(A, 5)
    check(action() == ACTION_SWITCHING, label .. ": slide animation did not start")
    settle(to)
    expected[from], expected[to] = expected[to], expected[from]
    local order = checkOrder(label)
    local used, live = heap()
    log(label, string.format("slots:%d-%d,order:%s,heap:%d,blocks:%d,releases:%d,dma_requests:%d",
        from, to, order, used, live, releases - freed, dmaRequests - count))
end

-- B at "Move to where?", A on the same Pokemon, or A on CANCEL.
local function cancel(how, from)
    cancels = cancels + 1
    local label = "cancel" .. cancels
    local usedBefore, liveBefore = heap()
    startSwitch(from)
    local back = from
    if how == "b" then
        moveTo((from + 1) % PARTY_COUNT, destination)
        back = destination()
        press(B, 10)
    elseif how == "same" then
        press(A, 10)
    else
        moveTo(SLOT_CANCEL, destination)
        back = SLOT_CANCEL
        press(A, 10)
    end
    settle(back)
    local order = checkOrder(label)
    local used, live = heap()
    log(label, string.format("how:%s,order:%s,heap_delta:%d,blocks_delta:%d",
        how, order, used - usedBefore, live - liveBefore))
end

---------------------------------------------------------------------------
-- Scenario
---------------------------------------------------------------------------
local function newGame()
    wait(700)
    for i = 1, 1500 do
        if isCb2("CB2_Overworld") then break end
        press(i % 6 == 0 and START or A, 20)
    end
    waitFor("overworld", 3000, function() return isCb2("CB2_Overworld") end)
    wait(180)
    call("FlagSet", FLAG_SYS_POKEMON_GET)
    call("ZeroPlayerPartyMons")
    call("ScriptGiveMon", RATTATA, 5)
    call("ScriptGiveMon", PIDGEY, 6)
    call("ScriptGiveMon", CATERPIE, 7)
    wait(120)
end

local function record(prefix)
    local used, live = heap()
    log(prefix .. "_heap", used)
    log(prefix .. "_blocks", live)
end

local PAIRS = {{0, 1}, {1, 2}, {2, 0}, {1, 0}, {2, 1}, {0, 2}}

local main = coroutine.create(function()
    wait(1)
    for i, byte in ipairs(CFG.stub) do emu:write8(STUB + i - 1, byte) end
    newGame()
    original = party()
    expected = {[0] = 0, [1] = 1, [2] = 2}
    check(original[0] ~= original[1] and original[1] ~= original[2] and original[0] ~= original[2],
        "party Pokemon are not distinguishable")
    watchBuffers()

    record("field_before")
    openParty("first open")
    record("party_before")
    shot("party-before")

    for i = 1, CFG.swaps do
        local pair = PAIRS[(i - 1) % #PAIRS + 1]
        swap(pair[1], pair[2])
        if i == 3 then
            cancel("b", 0)
            cancel("same", 1)
            cancel("button", 2)
        end
    end
    record("party_after")
    shot("party-after-swaps")
    cancel("b", 1)
    cancel("same", 2)
    cancel("button", 0)

    closeParty("field after close")
    record("field_after")
    openParty("reopen")
    record("party_reopened")
    log("reopened_order", checkOrder("reopen"))
    shot("party-reopened")
    swap(0, 1) -- the menu still swaps after reopening
    closeParty("field after second close")
    record("field_end")
    log("final_order", checkOrder("end"))

    log("swaps", swaps)
    log("cancels", cancels)
    log("releases", releases)
    log("release_checks", releaseInspected)
    log("dma_requests", dmaRequests)
    log("dma_bytes_from_buffers", dmaFromBuffer)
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
