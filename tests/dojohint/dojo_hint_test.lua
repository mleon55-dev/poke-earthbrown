-- Fighting Dojo breeding hint, autorun inside mGBA 0.11. run.py prepends a CFG
-- table. The helpers down to the Dojo section are those of
-- tests/fossilreward/fossil_reward_test.lua; run.py's docstring says which parts
-- are button input and which are fixtures.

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
local S, C, M, O = CFG.sym, CFG.const, CFG.map, CFG.opts

local KEY_ITEMS, KEY_SLOTS, ENCRYPTION_KEY, FLAGS = 0x3B8, 30, 0xF20, 0xEE0
local STARTMENU_SAVE, QL_STATE_PLAYBACK = 4, 2
local MAP_OFFSET = 7
local PARTY_SIZE, BOX_SLOTS, BOXMON, MON = 6, 14 * 30, 80, 100
local LAB_SCIENTIST = 2 -- local ID in the experiment room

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

local checks = 0
local function check(ok, message)
    checks = checks + 1
    if not ok then
        shot("failed")
        error(message .. " (player " .. at() .. " map " .. map() .. ")")
    end
end

local function same(got, wanted, what)
    check(got == wanted, string.format("%s is %s, wanted %s", what, tostring(got), tostring(wanted)))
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
local function flag(name)
    local id = C[name]
    return (emu:read8(sb1() + FLAGS + id // 8) >> (id % 8)) & 1
end

local function var(name) return call("VarGet", C[name]) & 0xFFFF end
-- The four substructures are encrypted and reordered by personality.
local ORDERS = {[0] = "GAEM", "GAME", "GEAM", "GEMA", "GMAE", "GMEA", "AGEM", "AGME", "AEGM", "AEMG", "AMGE",
    "AMEG", "EGAM", "EGMA", "EAGM", "EAMG", "EMGA", "EMAG", "MGAE", "MGEA", "MAGE", "MAEG", "MEGA", "MEAG"}

local function speciesAt(address)
    local personality, ot = emu:read32(address), emu:read32(address + 4)
    local position = ORDERS[personality % 24]:find("G") - 1
    return (emu:read32(address + 32 + 12 * position) ~ personality ~ ot) & 0xFFFF
end

local function partyCount() return emu:read8(S.gPlayerPartyCount) end

-- How many of a species the party and the PC hold together.
local function copies(name)
    local total = 0
    for i = 0, PARTY_SIZE - 1 do
        if speciesAt(S.gPlayerParty + MON * i) == C[name] then total = total + 1 end
    end
    local box = emu:read32(S.gPokemonStoragePtr) + 4
    for i = 0, BOX_SLOTS - 1 do
        if speciesAt(box + BOXMON * i) == C[name] then total = total + 1 end
    end
    return total
end

---------------------------------------------------------------------------
-- Watching the game
---------------------------------------------------------------------------
local seen = {}
local talkLog = {texts = {}, lists = {}}
local yesNoOpen, listOpen = false, false

local function watch()
    local function once(label, name)
        emu:setBreakpoint(function() seen[label] = true end, S[name])
    end
    once("hofEntry", "EnterHallOfFame")
    once("continued", "CB2_ContinueSavedGame")
    once("recap", "CB2_EnterFieldFromQuestLog")
    emu:setBreakpoint(function() yesNoOpen = true end, S.ScriptMenu_YesNo)
    emu:setBreakpoint(function()
        listOpen = true
        talkLog.lists[#talkLog.lists + 1] = emu:readRegister("r2") & 0xFF
    end, S.ScriptMenu_Multichoice)
    emu:setBreakpoint(function()
        local name = CFG.text[emu:readRegister("r0")]
        if name then talkLog.texts[#talkLog.texts + 1] = name end
    end, S.ShowFieldMessage)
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

local function continueGame()
    wait(700)
    same(emu:read16(S.gSaveFileStatus), 1, "save load status")
    for _ = 1, 1500 do
        if hasContinued() then break end
        press(A, 40)
    end
    check(hasContinued(), "Continue never ran")
    for _ = 1, 12 do press(B, 60) end
    toOverworld()
    dismiss()
end

local function objects()
    local list = {}
    for i = 0, 15 do
        local o = S.gObjectEvents + 0x24 * i
        local flags = emu:read32(o)
        if flags & 1 == 1 and flags & 0x10000 == 0 then -- active, not the player
            list[#list + 1] = {id = emu:read8(o + 8), x = s16(o + 0x10) - MAP_OFFSET, y = s16(o + 0x12) - MAP_OFFSET}
        end
    end
    return list
end

local function occupied()
    local blocked = {}
    for _, o in ipairs(objects()) do blocked[o.x .. "," .. o.y] = true end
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

-- NPCs wander, so a blocked step plans again.
local function walkTo(tx, ty)
    for _ = 1, 20 do
        local x, y = pos()
        if x == tx and y == ty then break end
        local steps = path(tx, ty)
        if steps then
            for _, name in ipairs(steps) do
                if not step(name) then break end
            end
        else
            wait(40)
        end
    end
    wait(10)
    same(at(), tx .. "," .. ty, "position after walking")
end

local function face(name)
    emu:setKeys(BY[name].key)
    wait(12)
    emu:setKeys(0)
    wait(20)
end

local function warpTo(destination, x, y)
    call("SetWarpDestination", destination % 256, destination // 256, 0xFFFFFFFF, x, y)
    call("DoWarp")
    wait(60)
    waitFor("warp", 1200, function() return map() == destination end)
    wait(60)
    settle()
end

-- Walk through a door or exit mat by holding one direction until the map changes.
local function leaveBy(name, destination)
    emu:setKeys(BY[name].key)
    waitFor("map " .. destination, 900, function() return map() == destination end)
    emu:setKeys(0)
    wait(90)
    settle()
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
end

---------------------------------------------------------------------------
-- Conversations
---------------------------------------------------------------------------
local function resetTalk()
    talkLog = {texts = {}, lists = {}}
    yesNoOpen, listOpen = false, false
end

-- Read on until the field is free again. A yes/no box gets answer; a list gets
-- its first entry. B reads text on and never starts a new conversation.
local function finishTalk(answer, pictures)
    local calm, page = 0, 0
    for _ = 1, 600 do
        if listOpen then
            listOpen = false
            wait(40)
            if pictures then shot(pictures .. "-list") end
            press(A, 40)
        elseif yesNoOpen then
            yesNoOpen = false
            wait(30)
            local reply = answer
            if type(answer) == "table" then reply = table.remove(answer, 1) end
            check(reply ~= nil, "a yes/no box nobody expected")
            press(reply and A or B, 40)
        elseif idle() then
            calm = calm + 1
            if calm > 3 then return end
            wait(10)
        else
            calm = 0
            if pictures then
                wait(150) -- let the page finish printing
                page = page + 1
                shot(pictures .. "-" .. page)
            end
            -- B would answer no, or close a list, that opened during that wait.
            if not listOpen and not yesNoOpen then press(B, 24) end
        end
    end
    check(false, "the conversation never ended")
end

local function talk(answer, pictures)
    resetTalk()
    press(A, 30)
    check(not idle(), "nothing answered the A button")
    finishTalk(answer, pictures)
    return talkLog
end
-- The conversation showed exactly these lines from that map, in this order.
local function said(log_, prefix, expected)
    local got = {}
    for _, name in ipairs(log_.texts) do
        if name:sub(1, #prefix) == prefix then got[#got + 1] = name:sub(#prefix + 1) end
    end
    same(table.concat(got, " "), expected, "lines shown")
end
local function giveMewtwo()
    call("ScriptGiveMon", C.SPECIES_MEWTWO, 100)
    same(partyCount(), 1, "party size")
end


---------------------------------------------------------------------------
-- Dojo
---------------------------------------------------------------------------
local DOJO, CARE = "SaffronCity_Dojo_Text_", "DayCare_Text_"
local SCRATCH = 0x0203FB00
local HINT = "StayAndTrainWithUs BreedingHint"
local MINE = O.reward == "lee" and "SPECIES_HITMONLEE" or "SPECIES_HITMONCHAN"
local OTHER = O.reward == "lee" and "SPECIES_HITMONCHAN" or "SPECIES_HITMONLEE"
local BALL_X = {lee = 5, chan = 7}
local OTHER_BALL = O.reward == "lee" and "chan" or "lee"

local function game(name) return call("VarGet", C[name]) end

local function partySpecies()
    local list = {}
    for i = 0, partyCount() - 1 do list[#list + 1] = speciesAt(S.gPlayerParty + MON * i) end
    return table.concat(list, " ")
end

local function speciesList(...)
    local list = {}
    for _, name in ipairs({...}) do list[#list + 1] = C[name] end
    return table.concat(list, " ")
end

local function talkMaster(pictures)
    walkTo(6, 6)
    face("up")
    return talk(nil, pictures)
end

local function askForHint(pictures)
    said(talkMaster(pictures), DOJO, HINT)
    same(flag("FLAG_GOT_HITMON_FROM_DOJO"), 1, "got a Dojo reward")
end

local function otherRefused()
    local party = partySpecies()
    walkTo(BALL_X[OTHER_BALL], 4)
    face("up")
    said(talk(true), DOJO, "BetterNotGetGreedy")
    same(partySpecies(), party, "party after asking for the other reward")
    same(copies(OTHER), 0, "copies of the other reward")
end

local PHASES = {}

function PHASES.get()
    newGame()
    giveMewtwo()
    -- Warp in two tiles below the Karate Master, who sees the player and starts.
    call("SetWarpDestination", M.DOJO % 256, M.DOJO // 256, 0xFFFFFFFF, 6, 6)
    call("DoWarp")
    waitFor("warp", 1200, function() return map() == M.DOJO end)
    wait(120)
    for _ = 1, 200 do
        if inBattle() then break end
        press(A, 30)
    end
    check(inBattle(), "the Karate Master battle never started")
    for _ = 1, 3000 do
        if not inBattle() and isCb2("CB2_Overworld") then break end
        press(A, 12)
    end
    check(not inBattle(), "the Karate Master battle did not finish")
    finishTalk(nil)
    said(talkMaster(), DOJO, "ChoosePrizedFightingMon")
    walkTo(BALL_X[O.reward], 4)
    face("up")
    talk({true, false}) -- take it, no nickname
    same(partySpecies(), speciesList("SPECIES_MEWTWO", MINE), "party after the gift")
    same(flag("FLAG_GOT_HITMON_FROM_DOJO"), 1, "got a Dojo reward")
    askForHint("hint")
    askForHint()
    otherRefused()
    askForHint()
    save()
end

function PHASES.reload()
    continueGame()
    askForHint()
    askForHint()
    otherRefused()
end

---------------------------------------------------------------------------
-- Breeding
---------------------------------------------------------------------------
local DAYCARE = 0x2F80 -- SaveBlock1.daycare
local STEPS1, PERSONALITY_WAITING, HATCH_COUNTER = DAYCARE + 0x8C + 0x88, DAYCARE + 0x118, DAYCARE + 0x11A

local function inCare(slot) return speciesAt(sb1() + DAYCARE + 0x8C * slot) end

-- Hand over the party Pokémon in slot 1, from the party menu the Day Care opened.
local function chooseSecondSlot()
    for _ = 1, 300 do
        if not isCb2("CB2_Overworld") then break end
        press(A, 30)
    end
    check(not isCb2("CB2_Overworld"), "the party menu never opened")
    wait(120)
    press(DOWN, 20)
    press(A, 40)
    press(A, 40)
    waitFor("return from the party menu", 2000, function() return isCb2("CB2_Overworld") end)
    wait(90)
end

local function deposit()
    warpTo(M.CARE, 2, 4)
    face("up")
    resetTalk()
    press(A, 30)
    chooseSecondSlot()
    resetTalk() -- the first offer was a yes/no box too
    -- It is stored once the reply is read; then it offers to raise one more.
    for _ = 1, 60 do
        if yesNoOpen then break end
        press(B, 30)
    end
    check(yesNoOpen, "no offer to raise another")
    same(inCare(0), C[MINE], "first Day Care slot")
    yesNoOpen = false
    wait(30)
    press(A, 40)
    chooseSecondSlot()
    for _ = 1, 60 do
        if idle() then break end
        press(B, 30)
    end
    settle()
    same(inCare(1), C.SPECIES_DITTO, "second Day Care slot")
    same(partySpecies(), speciesList("SPECIES_MEWTWO"), "party after depositing")
end

local side = 2
local function pace()
    side = side == 2 and 3 or 2
    check(step(side == 3 and "right" or "left"), "could not pace in the Day Care")
end

-- Each try sets the Ditto's step count one short of the check, then takes a
-- real step, so the game's own compatibility roll decides.
local function waitForEgg()
    for try = 1, 200 do
        emu:write32(sb1() + STEPS1, 0xFE)
        pace()
        if emu:read16(sb1() + PERSONALITY_WAITING) ~= 0 then
            log("eggTries", try)
            return
        end
    end
    check(false, "no egg after 200 rolls")
end

local function eggInParty()
    return partyCount() == 2 and (emu:read8(S.gPlayerParty + MON + 19) & 4) ~= 0
end

local function collectEgg()
    walkTo(4, 7)
    leaveBy("down", M.ISLAND)
    walkTo(15, 14)
    face("right")
    talk(true, "egg")
    same(partySpecies(), speciesList("SPECIES_MEWTWO", "SPECIES_TYROGUE"), "party with the egg")
    check(eggInParty(), "it is not an egg")
end

-- The hatch countdown ticks once per 255 steps; set the counter one short.
local function hatch()
    warpTo(M.CARE, 2, 4)
    side = 2
    local cycles = 0
    for _ = 1, 80 do
        emu:write8(sb1() + HATCH_COUNTER, 254)
        side = side == 2 and 3 or 2
        step(side == 3 and "right" or "left")
        cycles = cycles + 1
        if not idle() then break end
    end
    check(not idle(), "the egg never started to hatch")
    log("eggCycles", cycles)
    shot("hatching")
    for _ = 1, 300 do
        press(B, 30)
        if idle() and not eggInParty() then break end
    end
    settle()
    check(not eggInParty(), "still an egg")
    same(partySpecies(), speciesList("SPECIES_MEWTWO", "SPECIES_TYROGUE"), "party after hatching")
end

function PHASES.breed()
    continueGame()
    askForHint()
    call("EnableNationalPokedex")
    call("VarSet", C.VAR_MAP_SCENE_FOUR_ISLAND, 1)
    call("ScriptGiveMon", C.SPECIES_DITTO, 30)
    same(partySpecies(), speciesList("SPECIES_MEWTWO", MINE, "SPECIES_DITTO"), "party before the Day Care")
    deposit()
    waitForEgg()
    collectEgg()
    hatch()
    save()
end

---------------------------------------------------------------------------
-- Evolution
---------------------------------------------------------------------------
local function tyrogue() return S.gPlayerParty + MON end
local function level() return emu:read8(tyrogue() + 84) end
local function stats() return emu:read16(tyrogue() + 90), emu:read16(tyrogue() + 92) end

local function setData(field, value)
    emu:write32(SCRATCH, value)
    call("SetMonData", tyrogue(), C[field], SCRATCH)
end

-- Attack and Defense IVs that give the wanted relation at level 20 under this
-- Tyrogue's nature (both base stats are 35).
local function chooseIVs(relation)
    local nature = emu:read32(tyrogue()) % 25
    local up, down = nature // 5, nature % 5
    local function stat(iv, index)
        local n = (70 + iv) * 20 // 100 + 5
        if up ~= down and up == index then return n * 110 // 100 end
        if up ~= down and down == index then return n * 90 // 100 end
        return n
    end
    for a = 0, 31 do
        for d = 0, 31 do
            local x, y = stat(a, 0), stat(d, 1)
            if (relation == "gt" and x > y) or (relation == "lt" and x < y) or (relation == "eq" and x == y) then
                return a, d
            end
        end
    end
    check(false, "no IVs give " .. relation .. " under nature " .. nature)
end

local bagShown = false
local function useRareCandy()
    local before = level()
    call("AddBagItem", C.ITEM_RARE_CANDY, 1)
    press(START, 40)
    for _ = 1, 10 do
        if emu:read8(S.sStartMenuOrder + emu:read8(S.sStartMenuCursorPos)) == 2 then break end
        press(DOWN, 15)
    end
    press(A, 120)
    check(isCb2("CB2_BagMenuRun"), "the Bag did not open")
    press(A, 40) -- the candy
    press(A, 90) -- USE
    wait(60)
    for _ = 1, 8 do -- the party cursor is remembered between uses
        if emu:read8(S.gPartyMenu + 9) == 1 then break end
        press(DOWN, 20)
    end
    same(emu:read8(S.gPartyMenu + 9), 1, 'party cursor on Tyrogue')
    press(A, 60)
    -- A reads on. Never B here: it would stop the evolution.
    local calm = 0
    for _ = 1, 400 do
        if level() > before and isCb2("CB2_BagMenuRun") then
            calm = calm + 1
            if calm > 8 then break end
            wait(20)
        else
            calm = 0
            press(A, 30)
        end
    end
    same(level(), before + 1, "level after the Rare Candy")
    for _ = 1, 30 do
        if idle() then break end
        press(B, 60)
    end
    settle()
end

local WANTED = {gt = "SPECIES_HITMONLEE", lt = "SPECIES_HITMONCHAN", eq = "SPECIES_HITMONTOP"}

function PHASES.evolve()
    continueGame()
    same(speciesAt(tyrogue()), C.SPECIES_TYROGUE, "hatched Pokémon")
    local atkIV, defIV = chooseIVs(O.relation)
    setData("MON_DATA_ATK_IV", atkIV)
    setData("MON_DATA_DEF_IV", defIV)
    setData("MON_DATA_ATK_EV", 0)
    setData("MON_DATA_DEF_EV", 0)
    -- Read Tyrogue own level 20 stats first: after the evolution they are gone.
    setData("MON_DATA_EXP", 20 * 20 * 20)
    call("CalculateMonStats", tyrogue())
    local x, y = stats()
    check((O.relation == "gt" and x > y) or (O.relation == "lt" and x < y) or (O.relation == "eq" and x == y),
        "Tyrogue stats are not " .. O.relation)
    log("tyrogue", string.format("atk:%d def:%d", x, y))
    setData("MON_DATA_EXP", 18 * 18 * 18) -- medium fast
    call("CalculateMonStats", tyrogue())
    same(level(), 18, "level set up")
    useRareCandy()
    same(speciesAt(tyrogue()), C.SPECIES_TYROGUE, "species at level 19")
    useRareCandy()
    local atk, def = stats()
    local evolved = speciesAt(tyrogue())
    log("stats", string.format("level:%d atk:%d def:%d species:%d", level(), atk, def, evolved))
    same(evolved, C[WANTED[O.relation]], "evolution")
    shot("evolved")
end

local main = coroutine.create(function()
    wait(1)
    watch()
    PHASES[CFG.phase]()
    log("party", partySpecies())
end)

local finished = false
log("started", 1)
callbacks:add("frame", function()
    if finished then return end
    local ok, err = coroutine.resume(main)
    if not ok then log("error", err) end
    if not ok or coroutine.status(main) == "dead" then
        finished = true
        log("checks", checks)
        log("done", 1)
    end
end)
