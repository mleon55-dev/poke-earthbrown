-- Help melodies and Thunder/Thunderbolt in one boot, autorun inside mGBA 0.11.
-- chain.py prepends a CFG table (symbols, code bytes, maps, log and screenshots).
--
-- One new game, no reset, in this order:
--   jigglypuff1  flute1  thunder  jigglypuff2  thunderbolt  flute2  final
--
-- The Help steps and sound probes follow tests/helpmelody; the battles, the
-- held track clear and the orphan scan follow tests/thunderaudio. Setup calls
-- game functions; Help, the items, the NPC and the battle menus are driven with
-- button presses. In each battle the main thread is held at the first track
-- clear of the first move until one VBlank interrupt has run.
--
-- Records are step|kind|fields...

local MAILBOX, STUB, SPIN, SPIN_MAILBOX = 0x0203FF00, 0x0203FD00, 0x0203FE00, 0x0203FF40
local A, B, SELECT, START, RIGHT, LEFT, UP, DOWN, R, L = 1, 2, 4, 8, 16, 32, 64, 128, 256, 512
local S = CFG.sym

local MUS_JIGGLYPUFF, MUS_POKE_FLUTE, SE_SELECT = 276, 338, 5
local PIKACHU, SNORLAX, SPLASH, ITEM_POKE_FLUTE = 25, 143, 150, 350
local THUNDERBOLT, THUNDER = 85, 87
local FLAG_GOT_POKE_FLUTE, FLAG_SYS_POKEMON_GET = 0x23D, 0x828
local SETUP_SEED, BATTLE_SEED = 0x5EED0001, 0x1234ABCD
local BATTLE_MON_SIZE, HP = 0x58, 0x28
local TRACK_SIZE, TRACK_CHAN = 0x50, 0x20
local CHAN_SIZE, CHAN_NEXT, SOUND_CHANS = 0x40, 0x34, 0x50
local SF_ON, SF_STOP = 0xC7, 0x40

local out = assert(io.open(CFG.log, "w"))
local step = "setup"
local function log(...)
    local fields = {step, ...}
    for i, v in ipairs(fields) do fields[i] = tostring(v) end
    out:write(table.concat(fields, "|"), "\n")
    out:flush()
end

local frame = 0
local observe -- per-frame sampler while a melody is watched

local function wait(n)
    for _ = 1, n do coroutine.yield() end
end

local function press(key, after)
    emu:setKeys(key)
    wait(3)
    emu:setKeys(0)
    wait(after or 20)
end

local function shot(name) emu:screenshot(CFG.dir .. "/" .. step .. "-" .. name .. ".png") end
local function cb2() return emu:read32(S.gMain + 4) end
local function isCb2(name) return cb2() == S[name] + 1 end
local function sb1() return emu:read32(S.gSaveBlock1Ptr) end
local function map() return emu:read8(sb1() + 4) + 256 * emu:read8(sb1() + 5) end
local function locked() return emu:read8(S.sLockFieldControls) ~= 0 end
local function inHelp() return emu:read8(S.sInHelpSystem) ~= 0 end
local function fieldIdle() return isCb2("CB2_Overworld") and not locked() end

local function check(ok, message)
    if not ok then
        shot("failed")
        error(message)
    end
end

local function waitFor(what, limit, predicate)
    for _ = 1, limit do
        if predicate() then return end
        coroutine.yield()
    end
    shot("timeout")
    error(string.format("timed out waiting for %s (callback2=%08x)", what, cb2()))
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
-- Sound engine state
---------------------------------------------------------------------------
local PLAYERS = {
    {"BGM", "gMPlayTrack_BGM", 10}, {"SE1", "gMPlayTrack_SE1", 3},
    {"SE2", "gMPlayTrack_SE2", 9}, {"SE3", "gMPlayTrack_SE3", 1},
    {"CRY", "gPokemonCryTracks", 4},
}

local function channelBase(index)
    if index < 12 then return S.gSoundInfo + SOUND_CHANS + CHAN_SIZE * index end
    return emu:read32(S.gSoundInfo + 0x1C) + CHAN_SIZE * (index - 12)
end

-- Channels that are playing, not told to stop, and held by no track's list.
local function orphans()
    local owned, found = {}, {}
    for _, player in ipairs(PLAYERS) do
        for i = 0, player[3] - 1 do
            local chan = emu:read32(S[player[2]] + TRACK_SIZE * i + TRACK_CHAN)
            for _ = 1, 20 do
                if chan == 0 then break end
                owned[chan] = true
                chan = emu:read32(chan + CHAN_NEXT)
            end
        end
    end
    local maxChans = emu:read8(S.gSoundInfo + 6)
    for index = 0, 15 do
        if index < maxChans or index >= 12 then
            local base = channelBase(index)
            local flags = emu:read8(base)
            if (flags & SF_ON) ~= 0 and (flags & SF_STOP) == 0 and not owned[base] then
                local wav, looped = 0, 0
                if index < 12 then
                    wav = emu:read32(base + 0x24)
                    if wav >= 0x08000000 then looped = (emu:read16(wav + 2) & 0xC000) ~= 0 and 1 or 0 end
                end
                found[#found + 1] = {index = index, wav = wav, looped = looped}
            end
        end
    end
    return found
end

local seen = {}
-- A note can be between lists for part of an update, so an orphan is reported
-- only once it has lasted three samples.
local function watchOrphans()
    local now = {}
    for _, info in ipairs(orphans()) do
        local key = info.index .. ":" .. info.wav
        now[key] = (seen[key] or 0) + 1
        if now[key] == 3 then log("orphan", frame, info.index, string.format("%08x", info.wav), info.looped) end
    end
    seen = now
end

local function snapshot(label)
    local found, looped = orphans(), 0
    for _, info in ipairs(found) do looped = looped + info.looped end
    log("snap", label, #found, looped)
end

local function busy(info)
    local status = emu:read32(info + 4)
    return (status & 0xFFFF) ~= 0 and (status >> 31) == 0
end

local function pcmPeak()
    local peak = 0
    for _ = 1, 30 do
        for i = 0, 3167, 4 do
            local word = emu:read32(S.gSoundInfo + 0x350 + i)
            for shift = 0, 24, 8 do
                local v = (word >> shift) & 0xFF
                if v > 127 then v = 256 - v end
                if v > peak then peak = v end
            end
        end
        wait(1)
    end
    return peak
end

---------------------------------------------------------------------------
-- Help during a melody
---------------------------------------------------------------------------
local watch

local function startWatch(song)
    watch = {song = emu:read32(S.gSongTable + 8 * song), start = nil, helpFrames = 0, helpEntries = 0,
             audibleInHelp = 0, audibleAfterHelp = 0, maxClock = 0, wasHelp = false, closed = false,
             clockAtEntry = -1, clockAtExit = -1}
    observe = true
end

-- Switched-on channels that an SE2 track's list holds. A channel's own track
-- pointer is not enough: a stuck Thunderbolt note held on SE2 keeps pointing
-- there although no track holds it, and would pass for the melody.
local function melodyChannels()
    local n = 0
    for i = 0, 8 do
        local chan = emu:read32(S.gMPlayTrack_SE2 + TRACK_SIZE * i + TRACK_CHAN)
        for _ = 1, 20 do
            if chan == 0 then break end
            if (emu:read8(chan) & SF_ON) ~= 0 then n = n + 1 end
            chan = emu:read32(chan + CHAN_NEXT)
        end
    end
    return n
end

local function observeWatch()
    local w, se2 = watch, S.gMPlayInfo_SE2
    local help, melody = inHelp(), emu:read32(se2) == w.song
    local clock = melody and emu:read32(se2 + 12) or -1
    if not w.start and melody and busy(se2) then w.start = frame end
    if not w.start then return end
    if help and not w.wasHelp then
        w.helpEntries = w.helpEntries + 1
        w.clockAtEntry = clock
    elseif w.wasHelp and not help then
        w.clockAtExit = clock
        w.closed = true
    end
    w.wasHelp = help
    if help then w.helpFrames = w.helpFrames + 1 end
    if melody then
        w.maxClock = math.max(w.maxClock, clock)
        if melodyChannels() > 0 then
            if help then w.audibleInHelp = w.audibleInHelp + 1
            elseif w.closed then w.audibleAfterHelp = w.audibleAfterHelp + 1 end
        end
    end
end

local function help(options)
    check(not inHelp(), "Help already open")
    press(L, 20)
    check(inHelp(), "Help did not open")
    shot("help-open")
    if options.intro then press(A, 30) end
    wait(options.hold)
    press(R, 20)
    waitFor("Help close", 120, function() return not inHelp() end)
    shot("help-closed")
end

-- Open Help 60 game frames into the melody, close it, and see the event out.
local function interrupt(finish)
    waitFor("melody", 600, function() return watch.start ~= nil end)
    waitFor("Help timing", 2000, function() return frame - watch.start - watch.helpFrames >= 60 end)
    help({hold = 60})
    local event = finish()
    log("help", watch.helpEntries, watch.helpFrames, watch.clockAtEntry, watch.clockAtExit, watch.maxClock,
        watch.audibleInHelp, watch.audibleAfterHelp, event)
    observe = false
    snapshot("after")
    shot("end")
end

local function warpTo(destination, x, y)
    call("SetWarpDestination", destination % 256, destination // 256, 0xFFFFFFFF, x, y)
    call("DoWarp")
    wait(60)
    waitFor("warp", 1200, function() return map() == destination and fieldIdle() end)
    wait(240) -- map music and popups settle
end

local function jigglypuff(name)
    step = name
    warpTo(CFG.maps.pewter, 2, 3)
    press(UP, 30)
    startWatch(MUS_JIGGLYPUFF)
    press(A, 1)
    interrupt(function()
        waitFor("Jigglypuff event end", 3000, function() return not inHelp() and fieldIdle() end)
        wait(180)
        return "released"
    end)
end

local function flute(name)
    step = name
    emu:write32(S.gPlayerParty + 0x50, 3) -- lead Pokemon asleep, for the flute to wake
    warpTo(CFG.maps.pallet, 6, 8)
    startWatch(MUS_POKE_FLUTE)
    emu:write16(sb1() + 0x296, ITEM_POKE_FLUTE) -- registered item
    press(SELECT, 30)
    for _ = 1, 40 do
        if watch.start then break end
        press(A, 10)
    end
    interrupt(function()
        waitFor("fanfare over", 2000, function() return not inHelp() and emu:read16(S.sFanfareCounter) == 0 end)
        wait(60)
        for _ = 1, 12 do
            if fieldIdle() then break end
            press(B, 40)
        end
        check(fieldIdle(), "did not get back to the field")
        wait(120)
        return "status:" .. emu:read32(S.gPlayerParty + 0x50)
    end)
end

---------------------------------------------------------------------------
-- Battles
---------------------------------------------------------------------------
local turn, calls, resuming = 0, 0, false

local function within(address, range) return address >= range[1] and address < range[2] end
local function force(value)
    emu:write32(S.gRngValue, (((value << 16) - 24691) * CFG.inverse) & 0xFFFFFFFF)
end

local function setBreakpoints()
    emu:setBreakpoint(function()
        local caller = emu:readRegister("lr") & ~1
        local sites = CFG.sites
        if within(caller, sites.Cmd_critcalc) then force(1)
        elseif within(caller, sites.Cmd_accuracycheck) then force(0)
        elseif within(caller, sites.Cmd_adjustnormaldamage) then force(0)
        elseif within(caller, sites.Cmd_seteffectwithchance) then force(99)
        end
    end, S.Random)

    emu:setBreakpoint(function()
        if resuming then
            resuming = false
            log("resumed", calls, emu:read32(S.gMain + 0x24))
            return
        end
        if turn == 0 then return end
        local track = emu:readRegister("r0")
        local player, info = "?", 0
        for _, p in ipairs(PLAYERS) do
            if track >= S[p[2]] and track < S[p[2]] + TRACK_SIZE * p[3] then
                player, info = p[1], S["gMPlayInfo_" .. p[1]]
            end
        end
        calls = calls + 1
        local inject = turn == 1 and calls == 1
        local index = (track - S["gMPlayTrack_" .. player]) // TRACK_SIZE
        log("imm", turn, calls, emu:read8(0x04000006), player, index,
            string.format("%08x", emu:read32(info)), inject and 1 or 0)
        if inject then
            log("held", turn, calls, emu:read8(0x04000006), player, index,
                string.format("%08x", emu:read32(info + 0x34)), emu:read32(S.gMain + 0x24))
            emu:write32(SPIN_MAILBOX, CFG.clear + 1)
            emu:write32(SPIN_MAILBOX + 4, S.gMain + 0x24)
            resuming = true
            emu:writeRegister("pc", SPIN)
        end
    end, CFG.clear)
end

local function awaitingAction()
    return isCb2("BattleMainCB2")
        and emu:read32(S.gBattlerControllerFuncs) == S.HandleInputChooseAction + 1
end

local function toActionMenu()
    for _ = 1, 100 do
        for _ = 1, 90 do
            if awaitingAction() then wait(30) return end
            coroutine.yield()
        end
        press(B, 1)
    end
    error("battle never asked for an action")
end

local function useMove()
    press(LEFT) press(UP) press(A)
    waitFor("move menu", 300, function()
        return emu:read32(S.gBattlerControllerFuncs) == S.HandleInputChooseMove + 1
    end)
    press(LEFT) press(UP)
    calls = 0
    turn = turn + 1
    press(A, 10)
    waitFor("move to start", 300, function() return not awaitingAction() end)
end

local function canWalk()
    local function position() return emu:read16(sb1()) .. "," .. emu:read16(sb1() + 2) end
    local start = position()
    for _, key in ipairs({DOWN, LEFT, RIGHT, UP}) do
        emu:setKeys(key)
        wait(30)
        emu:setKeys(0)
        wait(30)
        if position() ~= start then return true end
    end
    return false
end

local function battle(name, move)
    step = name
    turn = 0
    local options = emu:read32(S.gSaveBlock2Ptr) + 0x14
    emu:write16(options, emu:read16(options) & ~0x400) -- battle effects on
    log("battle_effects", (emu:read16(options) & 0x400) == 0 and "on" or "off")
    emu:write32(S.gRngValue, SETUP_SEED)
    call("ZeroPlayerPartyMons")
    call("ScriptGiveMon", PIKACHU, 30)
    call("SetMonMoveSlot", S.gPlayerParty, move, 0)
    call("CreateScriptedWildMon", SNORLAX, 70, 0)
    for i = 0, 3 do call("SetMonMoveSlot", S.gEnemyParty, SPLASH, i) end
    emu:write32(S.gRngValue, BATTLE_SEED)
    call("StartScriptedWildBattle")
    waitFor("battle", 2000, function() return isCb2("BattleMainCB2") end)
    toActionMenu()
    for _ = 1, 2 do
        useMove()
        toActionMenu()
        shot("menu" .. turn)
        snapshot("menu" .. turn)
    end
    emu:write16(S.gBattleMons + BATTLE_MON_SIZE + HP, 1)
    useMove()
    for _ = 1, 400 do
        if isCb2("CB2_Overworld") then break end
        press(B, 20)
    end
    waitFor("overworld after winning", 3000, function() return isCb2("CB2_Overworld") end)
    turn = 0
    log("outcome", emu:read8(S.gBattleOutcome))
    wait(600)
    snapshot("field")
    shot("field")
    log("walk", canWalk() and 1 or 0)
    -- Recovery in the same boot: map music advances and a new effect starts and ends.
    local clock = emu:read32(S.gMPlayInfo_BGM + 0xC)
    wait(120)
    log("bgm", emu:read32(S.gMPlayInfo_BGM + 0xC) - clock)
    call("m4aSongNumStart", SE_SELECT)
    wait(2)
    local played = busy(S.gMPlayInfo_SE1) or busy(S.gMPlayInfo_SE2)
    wait(120)
    local ended = not (busy(S.gMPlayInfo_SE1) or busy(S.gMPlayInfo_SE2))
    log("se", played and 1 or 0, ended and 1 or 0)
end

---------------------------------------------------------------------------
-- The chain
---------------------------------------------------------------------------
local function newGame()
    wait(700)
    for i = 1, 1500 do
        if isCb2("CB2_Overworld") then break end
        press(i % 6 == 0 and START or A, 20)
    end
    waitFor("overworld", 3000, function() return isCb2("CB2_Overworld") end)
    wait(180)
    for _ = 1, 8 do
        if fieldIdle() then break end
        press(B, 40)
    end
    check(fieldIdle(), "new game did not leave the field free")
end

local main = coroutine.create(function()
    wait(1)
    for i, byte in ipairs(CFG.stub) do emu:write8(STUB + i - 1, byte) end
    for i, byte in ipairs(CFG.spin) do emu:write8(SPIN + i - 1, byte) end
    newGame()
    setBreakpoints()
    call("FlagSet", FLAG_SYS_POKEMON_GET)
    call("FlagSet", FLAG_GOT_POKE_FLUTE)
    call("AddBagItem", ITEM_POKE_FLUTE, 1)
    call("ZeroPlayerPartyMons")
    call("ScriptGiveMon", PIKACHU, 30)
    wait(60)
    help({intro = true, hold = 30}) -- the first-time welcome, outside any melody

    jigglypuff("jigglypuff1")
    flute("flute1")
    battle("thunder", THUNDER)
    jigglypuff("jigglypuff2")
    battle("thunderbolt", THUNDERBOLT)
    flute("flute2")

    step = "final"
    call("m4aMPlayAllStop")
    wait(180)
    snapshot("silenced")
    log("pcm", pcmPeak())
end)

local finished = false
log("started", 1)
callbacks:add("frame", function()
    if finished then return end
    frame = frame + 1
    local ok, err = pcall(function()
        if observe then observeWatch() end
        if turn > 0 or frame % 4 == 0 then watchOrphans() end
    end)
    if ok then ok, err = coroutine.resume(main) end
    if not ok then log("error", err) end
    if not ok or coroutine.status(main) == "dead" then
        finished = true
        step = "all"
        log("done", 1)
    end
end)
