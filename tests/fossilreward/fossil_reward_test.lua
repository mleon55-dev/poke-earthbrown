-- Unchosen Mt. Moon fossil reward, autorun inside mGBA 0.11. run.py prepends a
-- CFG table (phase, options, symbols, constants, stub bytes, collision grids,
-- text names, log and shot folder).
--
-- The Miguel battle, the fossil choice, the walk through Pewter City into the
-- museum, the ticket, the researcher, the Old Amber scientist, the Cinnabar
-- scientist, the Hall of Fame, Continue and the saves are driven with button
-- input. Game functions are called, and memory written, only to build a starting
-- state: warps between places, a level 100 Mewtwo for the party, a Repel count,
-- and Key Items added to or removed from the Bag.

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
-- What the save holds
---------------------------------------------------------------------------
local function flag(name)
    local id = C[name]
    return (emu:read8(sb1() + FLAGS + id // 8) >> (id % 8)) & 1
end

local function var(name) return call("VarGet", C[name]) & 0xFFFF end

local function keyItemSlot(i)
    local key = emu:read32(emu:read32(S.gSaveBlock2Ptr) + ENCRYPTION_KEY) & 0xFFFF
    local slot = sb1() + KEY_ITEMS + 4 * i
    return emu:read16(slot), emu:read16(slot + 2) ~ key
end

-- Total quantity of an item in the Key Items pocket.
local function held(item)
    local total = 0
    for i = 0, KEY_SLOTS - 1 do
        local id, quantity = keyItemSlot(i)
        if id == C[item] then total = total + quantity end
    end
    return total
end

-- "helix dome amber" quantities.
local function fossils()
    return held("ITEM_HELIX_FOSSIL") .. held("ITEM_DOME_FOSSIL") .. held("ITEM_OLD_AMBER")
end

-- Choice flags, revival flags and the reward flag, as one line.
local function record()
    return string.format("mtmoon:%d got:%d%d%d revived:%d%d%d reward:%d", flag("FLAG_GOT_FOSSIL_FROM_MT_MOON"),
        flag("FLAG_GOT_HELIX_FOSSIL"), flag("FLAG_GOT_DOME_FOSSIL"), flag("FLAG_GOT_OLD_AMBER"),
        flag("FLAG_REVIVED_HELIX"), flag("FLAG_REVIVED_DOME"), flag("FLAG_REVIVED_AMBER"),
        flag("FLAG_EB_GOT_EXCAVATED_FOSSIL"))
end

local function wanted(state)
    local function bit(v) return v and 1 or 0 end
    return string.format("mtmoon:%d got:%d%d%d revived:%d%d%d reward:%d", bit(state.choice),
        bit(state.choice == "helix"), bit(state.choice == "dome"), bit(state.amber),
        bit(state.rhelix), bit(state.rdome), bit(state.ramber), bit(state.reward))
end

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

-- "Omanyte Kabuto Aerodactyl" counts.
local function revived()
    return copies("SPECIES_OMANYTE") .. copies("SPECIES_KABUTO") .. copies("SPECIES_AERODACTYL")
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
            check(answer ~= nil, "a yes/no box nobody expected")
            press(answer and A or B, 40)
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

local RESEARCHER = "PewterCity_Museum_1F_Text_"
local LAB = "CinnabarIsland_PokemonLab_ExperimentRoom_Text_"

-- The conversation showed exactly these lines from that map, in this order.
local function said(log_, prefix, expected)
    local got = {}
    for _, name in ipairs(log_.texts) do
        if name:sub(1, #prefix) == prefix then got[#got + 1] = name:sub(#prefix + 1) end
    end
    same(table.concat(got, " "), expected, "lines shown")
end

---------------------------------------------------------------------------
-- Places
---------------------------------------------------------------------------
-- From the Pokémon Center door to the museum's front door on foot, pay the
-- ticket, and stand below the researcher. Cut trees count as walls.
local function toResearcher()
    warpTo(M.PEWTER, 17, 26)
    walkTo(17, 7)
    leaveBy("up", M.MUSEUM)
    local x = pos()
    walkTo(x, 6)
    resetTalk()
    check(step("up"), "could not step onto the ticket trigger")
    finishTalk(true)
    same(var("VAR_MAP_SCENE_PEWTER_CITY_MUSEUM_1F"), 1, "ticket paid")
    walkTo(7, 8)
    face("up")
end

local function leaveMuseum()
    walkTo(14, 8)
    leaveBy("down", M.PEWTER)
end

local function sawPrefix(log_, prefix)
    for _, name in ipairs(log_.texts) do
        if name:sub(1, #prefix) == prefix then return true end
    end
    return false
end

-- Talk to the wandering fossil scientist from whichever side is free. He can
-- step away before A lands, on nothing or on a machine, so try until he answers.
local function talkToScientist(answer, pictures)
    for _ = 1, 30 do
        local him
        for _, o in ipairs(objects()) do
            if o.id == LAB_SCIENTIST then him = o end
        end
        check(him, "no fossil scientist")
        for _, d in ipairs(DIRS) do
            local x, y = him.x - d.dx, him.y - d.dy
            local sx, sy = pos()
            if (sx == x and sy == y) or path(x, y) then
                walkTo(x, y)
                face(d.name)
                resetTalk()
                press(A, 30)
                if not idle() then
                    finishTalk(answer, pictures)
                    if sawPrefix(talkLog, LAB) then return talkLog end
                end
                break -- he moved
            end
        end
        wait(60)
    end
    check(false, "could not reach the fossil scientist")
end

local function toLab() warpTo(M.LAB_ROOM, 9, 3) end

local SPECIES_OF = {helix = "SPECIES_OMANYTE", dome = "SPECIES_KABUTO", amber = "SPECIES_AERODACTYL"}
local ITEM_OF = {helix = "ITEM_HELIX_FOSSIL", dome = "ITEM_DOME_FOSSIL", amber = "ITEM_OLD_AMBER"}

-- Hand over the first fossil the lab lists, leave so it can be revived, come
-- back and collect it. Returns nothing; checks that it was the named one.
local function revive(which, pictures)
    local species, item = SPECIES_OF[which], ITEM_OF[which]
    local had, owned = copies(species), held(item)
    same(owned, 1, which .. " in the Bag before revival")
    toLab()
    local given = talkToScientist(true, pictures)
    said(given, LAB, "HaveYouAFossilForMe ThatFossilIsOfMonMakeItLiveAgain HandedFossilToWeirdDoctor TakesTimeGoForWalk")
    same(#given.lists, 1, "fossil lists shown")
    same(held(item), 0, which .. " taken from the Bag")
    warpTo(M.LAB_ENTRANCE, 25, 6) -- its map script finishes the revival
    toLab()
    local received = talkToScientist(false, pictures and pictures .. "-back")
    said(received, LAB, "FossilMonBackToLife ReceivedMonFromDoctor")
    same(copies(species), had + 1, "copies of " .. species)
end

local function nothingToRevive(expected)
    toLab()
    local t = talkToScientist(true)
    said(t, LAB, expected)
    same(#t.lists, 0, "fossil lists shown")
end

local function giveMewtwo()
    call("ScriptGiveMon", C.SPECIES_MEWTWO, 100)
    same(partyCount(), 1, "party size")
end

---------------------------------------------------------------------------
-- Choosing at Mt. Moon
---------------------------------------------------------------------------
local function chooseAtMtMoon(choice)
    giveMewtwo()
    call("VarSet", C.VAR_REPEL_STEP_COUNT, 250)
    warpTo(M.MT_MOON, 14, 12)
    same(record(), wanted({}), "record before choosing")
    check(step("up"), "could not step onto Miguel's trigger")
    for _ = 1, 200 do
        if inBattle() then break end
        press(B, 30)
    end
    check(inBattle(), "the Miguel battle never started")
    for _ = 1, 3000 do
        if not inBattle() and isCb2("CB2_Overworld") then break end
        press(A, 12)
    end
    check(not inBattle(), "the Miguel battle did not finish")
    finishTalk(nil)
    walkTo(choice == "dome" and 13 or 14, 8)
    face("up")
    talk(true, "choose")
    same(record(), wanted({choice = choice}), "record after choosing")
    same(fossils(), choice == "helix" and "100" or "010", "fossils after choosing")
end

---------------------------------------------------------------------------
-- Hall of Fame
---------------------------------------------------------------------------
local function enterHallOfFame()
    seen = {}
    call("SetWarpDestination", M.HALL_OF_FAME % 256, M.HALL_OF_FAME // 256, 0xFFFFFFFF, 5, 12)
    call("DoWarp")
    wait(60)
    waitFor("warp", 1200, function() return map() == M.HALL_OF_FAME end)
    for _ = 1, 3000 do
        if hasContinued() then break end
        press(A, 40)
    end
    check(seen.hofEntry, "the Hall of Fame did not run")
    check(hasContinued(), "Continue never ran after the credits")
    for _ = 1, 12 do press(B, 60) end
    toOverworld()
    dismiss()
    same(flag("FLAG_SYS_GAME_CLEAR"), 1, "game clear")
end

---------------------------------------------------------------------------
-- Bag filling
---------------------------------------------------------------------------
-- Hoenn key items, then POWDER JAR. 267 is an unused slot.
local function fillers()
    local list = {}
    for item = 259, 288 do
        if item ~= 267 then list[#list + 1] = item end
    end
    list[#list + 1] = 372
    return list
end

local function usedSlots()
    local used = 0
    for i = 0, KEY_SLOTS - 1 do
        if keyItemSlot(i) ~= 0 then used = used + 1 end
    end
    return used
end

local function fillKeyItems()
    local added = {}
    for _, id in ipairs(fillers()) do
        if call("AddBagItem", id, 1) & 0xFF == 1 then added[#added + 1] = id end
    end
    same(usedSlots(), KEY_SLOTS, "Key Items slots in use")
    return added
end

---------------------------------------------------------------------------
-- Phases
---------------------------------------------------------------------------
local PHASES = {}
local mine = O.choice
local other = mine == "helix" and "dome" or "helix"

local function offer(state, pictures)
    local before = held(ITEM_OF[other])
    local t = talk(nil, pictures)
    said(t, RESEARCHER, "ExcavationFoundFossil ReceivedExcavatedFossil ExcavationTakeToCinnabar")
    same(held(ITEM_OF[other]), before + 1, other .. " in the Bag")
    same(before, 0, other .. " held before the reward")
    state.reward = true
    same(record(), wanted(state), "record after the reward")
end

local function claimedAlready()
    local bag, mons = fossils(), revived()
    local t = talk(nil)
    said(t, RESEARCHER, "ExcavationClaimed")
    same(fossils(), bag, "fossils after asking again")
    same(revived(), mons, "revived Pokémon after asking again")
end

local function notYet(text)
    local before, bag = record(), fossils()
    local t = talk(nil, "refused")
    said(t, RESEARCHER, text)
    same(record(), before, "record after being refused")
    same(fossils(), bag, "fossils after being refused")
end

-- New game through the choice.
function PHASES.choice()
    newGame()
    chooseAtMtMoon(mine)
    save()
end

-- Before the League, the researcher offers nothing.
function PHASES.locked()
    continueGame()
    same(record(), wanted({choice = mine}), "record after reload")
    same(flag("FLAG_SYS_GAME_CLEAR"), 0, "game clear")
    toResearcher()
    notYet("ExcavationNotYet")
    leaveMuseum()
    save()
end

-- After the League, with a full pocket: nothing is claimed. Saved like that.
function PHASES.full()
    continueGame()
    enterHallOfFame()
    fillKeyItems()
    toResearcher()
    local bag = fossils()
    local t = talk(nil, "full")
    said(t, RESEARCHER, "ExcavationFoundFossil ExcavationNoRoom")
    same(fossils(), bag, "fossils with a full pocket")
    same(record(), wanted({choice = mine}), "record with a full pocket")
    leaveMuseum()
    save()
end

-- Reload, still refused while full, free one slot, claim once.
function PHASES.claim()
    continueGame()
    same(record(), wanted({choice = mine}), "record after reload")
    same(usedSlots(), KEY_SLOTS, "Key Items slots in use after reload")
    toResearcher()
    local t = talk(nil)
    said(t, RESEARCHER, "ExcavationFoundFossil ExcavationNoRoom")
    local freed = false
    for _, id in ipairs(fillers()) do
        if not freed and call("RemoveBagItem", id, 1) & 0xFF == 1 then freed = true end
    end
    check(freed, "could not free a slot")
    offer({choice = mine}, "claim")
    claimedAlready()
    for _, id in ipairs(fillers()) do call("RemoveBagItem", id, 1) end
    leaveMuseum()
    toResearcher()
    claimedAlready()
    save()
end

-- Reload with both fossils unrevived and revive both.
function PHASES.revive()
    continueGame()
    local state = {choice = mine, reward = true}
    same(record(), wanted(state), "record after reload")
    same(fossils(), "110", "fossils after reload")
    toResearcher()
    claimedAlready()
    -- The lab lists the Helix Fossil first.
    revive("helix", "helix")
    state.rhelix = true
    same(revived(), "100", "revived after the Helix Fossil")
    revive("dome", "dome")
    state.rdome = true
    same(revived(), "110", "revived after both")
    same(record(), wanted(state), "record after both revivals")
    same(fossils(), "000", "fossils after both revivals")
    save()
end

-- Reload after revival: still used, and the lab has nothing to do.
function PHASES.after()
    continueGame()
    local state = {choice = mine, reward = true, rhelix = true, rdome = true,
        amber = O.amber, ramber = O.amber}
    same(record(), wanted(state), "record after reload")
    for _ = 1, 2 do
        toResearcher()
        claimedAlready()
        leaveMuseum()
    end
    same(fossils(), "000", "fossils")
    same(revived(), O.amber and "111" or "110", "revived")
    -- Retail says goodbye only once Old Amber is revived too.
    nothingToRevive(O.amber and "YouComeAgain" or "HaveYouAFossilForMe NoIsTooBad")
end

local function takeOldAmber()
    warpTo(M.MUSEUM, 21, 4) -- the back room, which needs Cut to reach
    face("up")
    talk(nil)
    same(flag("FLAG_GOT_OLD_AMBER"), 1, "got Old Amber")
    same(held("ITEM_OLD_AMBER"), 1, "Old Amber in the Bag")
end

-- On the build from before the reward: choose, revive, clear the League, save.
function PHASES.old()
    newGame()
    chooseAtMtMoon(mine)
    local state = {choice = mine}
    revive(mine)
    state[mine == "helix" and "rhelix" or "rdome"] = true
    if O.amber then
        takeOldAmber()
        revive("amber")
        state.amber, state.ramber = true, true
        nothingToRevive("YouComeAgain") -- everything retail offers is done
    end
    enterHallOfFame()
    same(record(), wanted(state), "record on the old build")
    same(fossils(), "000", "fossils after revival")
    save()
end

-- That save on the new build: the reward still follows the original choice.
function PHASES.upgrade()
    continueGame()
    local state = {choice = mine, amber = O.amber, ramber = O.amber}
    state[mine == "helix" and "rhelix" or "rdome"] = true
    same(record(), wanted(state), "record from the old save")
    same(fossils(), "000", "fossils in the old save")
    if O.amber then
        nothingToRevive("YouComeAgain")
    end
    toResearcher()
    offer(state, "claim")
    claimedAlready()
    leaveMuseum()
    revive(other, "reward")
    state.rhelix, state.rdome = true, true
    same(record(), wanted(state), "record after reviving the reward")
    same(revived(), O.amber and "111" or "110", "revived")
    save()
end

-- No Mt. Moon choice: nothing before or after the League.
function PHASES.nochoice()
    newGame()
    giveMewtwo()
    toResearcher()
    same(flag("FLAG_SYS_GAME_CLEAR"), 0, "game clear")
    notYet("ExcavationNotYet")
    leaveMuseum()
    enterHallOfFame()
    toResearcher()
    notYet("ExcavationNoChoice")
    same(record(), wanted({}), "record")
    same(fossils(), "000", "fossils")
    leaveMuseum()
    nothingToRevive("HaveYouAFossilForMe NoIsTooBad")
end

-- Old Amber and Aerodactyl, as on stock.
function PHASES.amber()
    newGame()
    giveMewtwo()
    takeOldAmber()
    revive("amber", "amber")
    same(record(), wanted({amber = true, ramber = true}), "record")
    same(revived(), "001", "revived")
    warpTo(M.MUSEUM, 21, 4)
    face("up")
    talk(nil)
    same(held("ITEM_OLD_AMBER"), 0, "Old Amber after asking again")
    nothingToRevive("HaveYouAFossilForMe NoIsTooBad")
    log("aerodactyl", copies("SPECIES_AERODACTYL"))
end

local main = coroutine.create(function()
    wait(1)
    watch()
    PHASES[CFG.phase]()
    log("record", record())
    log("fossils", fossils())
    log("revived", revived())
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
