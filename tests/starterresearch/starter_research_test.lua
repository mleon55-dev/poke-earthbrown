-- Kanto starter research quest, autorun inside mGBA 0.11. run.py prepends a CFG
-- table (phase, options, symbols, constants, stub bytes, collision grids, text
-- names, log and shot folder).
--
-- The opening choice, the rival battle, the Hall of Fame, every conversation
-- with the aide and Oak, Continue and the saves are driven with button input.
-- Game functions are called, and memory written, only to build a starting state:
-- warps, Pokédex entries, Bag contents, party and PC contents, and the script
-- state of a lab where the National Pokédex has already been handed out.

local MAILBOX, STUB, SCRATCH = 0x0203FD80, 0x0203FD00, 0x0203FCC0 -- unused top of EWRAM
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
local MON_DATA_SPECIES, FLAG_GET_CAUGHT, FLAG_SET_SEEN, FLAG_SET_CAUGHT = 11, 1, 2, 3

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

-- Total quantity of the letter in the Key Items pocket.
local function letters()
    local total = 0
    for i = 0, KEY_SLOTS - 1 do
        local id, quantity = keyItemSlot(i)
        if id == C.ITEM_REC_LETTER then total = total + quantity end
    end
    return total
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
local function partyMon(i) return S.gPlayerParty + MON * i end
local function boxMon(i) return emu:read32(S.gPokemonStoragePtr) + 4 + BOXMON * i end

-- How many of a species the party and the PC hold, as "party+pc".
local function copies(species)
    local party, pc = 0, 0
    for i = 0, PARTY_SIZE - 1 do
        if speciesAt(partyMon(i)) == species then party = party + 1 end
    end
    for i = 0, BOX_SLOTS - 1 do
        if speciesAt(boxMon(i)) == species then pc = pc + 1 end
    end
    return party .. "+" .. pc
end

local function caughtCount() return call("GetNationalPokedexCount", FLAG_GET_CAUGHT) & 0xFFFF end
local function isCaught(number) return call("GetSetPokedexFlag", number, FLAG_GET_CAUGHT) & 0xFF end

local function register(number)
    call("GetSetPokedexFlag", number, FLAG_SET_SEEN)
    call("GetSetPokedexFlag", number, FLAG_SET_CAUGHT)
end

-- Registers species from number 10 up, so the three starters stay as they are.
local function catchUpTo(total)
    local count = caughtCount()
    for number = 10, 386 do
        if count >= total then break end
        if isCaught(number) == 0 then
            register(number)
            count = count + 1
        end
    end
    same(caughtCount(), total, "caught count")
end

-- gStringVar1 as the number it holds.
local function bufferedNumber(name)
    local text = ""
    for i = 0, 5 do
        local c = emu:read8(S[name] + i)
        if c < 0xA1 or c > 0xAA then break end
        text = text .. (c - 0xA1)
    end
    return tonumber(text)
end

---------------------------------------------------------------------------
-- Watching the game
---------------------------------------------------------------------------
local seen = {}
local talkLog = {texts = {}, offers = {}, rated = false}
local yesNoOpen = false

local function watch()
    local function once(label, name)
        emu:setBreakpoint(function() seen[label] = true end, S[name])
    end
    once("hofEntry", "EnterHallOfFame")
    once("continued", "CB2_ContinueSavedGame")
    once("recap", "CB2_EnterFieldFromQuestLog")
    emu:setBreakpoint(function() yesNoOpen = true end, S.ScriptMenu_YesNo)
    emu:setBreakpoint(function()
        talkLog.offers[#talkLog.offers + 1] = emu:readRegister("r0") & 0xFFFF
    end, S.ScriptMenu_ShowPokemonPic)
    emu:setBreakpoint(function()
        local name = CFG.text[emu:readRegister("r0")]
        if name then talkLog.texts[#talkLog.texts + 1] = name end
    end, S.ShowFieldMessage)
    emu:setBreakpoint(function() talkLog.rated = true end, S.GetProfOaksRatingMessage)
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

-- busy: the destination starts a script of its own.
local function warpTo(destination, x, y, busy)
    call("SetWarpDestination", destination % 256, destination // 256, 0xFFFFFFFF, x, y)
    call("DoWarp")
    wait(60)
    waitFor("warp", 1200, function() return map() == destination end)
    wait(60)
    if not busy then settle() end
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
local function resetTalk() talkLog = {texts = {}, offers = {}, rated = false} end

-- Read on until the field is free again. answer(n) says whether to answer the
-- nth yes/no box with yes. B reads text on and never starts a new conversation.
local function finishTalk(answer)
    local asked, calm = 0, 0
    for _ = 1, 600 do
        if isCb2("CB2_NamingScreen") then
            wait(150)
            press(A, 30) -- type one letter
            press(START, 30)
            press(A, 90)
            talkLog.named = true
        elseif yesNoOpen then
            yesNoOpen = false
            wait(30)
            asked = asked + 1
            shot("yesno")
            check(answer, "a yes/no box nobody expected")
            press(answer(asked) and A or B, 40)
        elseif idle() then
            calm = calm + 1
            if calm > 3 then return end
            wait(10)
        else
            calm = 0
            press(B, 24)
        end
    end
    check(false, "the conversation never ended")
end

local function talk(answer)
    resetTalk()
    yesNoOpen = false
    press(A, 30)
    check(not idle(), "nothing answered the A button")
    finishTalk(answer)
    return talkLog
end

local function sawText(log_, suffix)
    for _, name in ipairs(log_.texts) do
        if name:sub(-#suffix) == suffix then return true end
    end
    return false
end

local AIDE, OAK = "Route15_WestEntrance_1F_Text_", "PalletTown_ProfessorOaksLab_Text_"

local function textList(log_)
    local names = {}
    for i, name in ipairs(log_.texts) do names[i] = name:match("_Text_(.*)$") or name end
    return table.concat(names, " ")
end

-- The conversation showed exactly these lines from that map, in this order.
local function said(log_, prefix, wanted)
    local got = {}
    for _, name in ipairs(log_.texts) do
        if name:sub(1, #prefix) == prefix then got[#got + 1] = name:sub(#prefix + 1) end
    end
    same(table.concat(got, " "), wanted, "lines shown")
end

local function toAide()
    warpTo(M.GATEHOUSE, 2, 6)
    walkTo(4, 5)
    face("up")
end

local function toOak()
    warpTo(M.LAB, 6, 11)
    walkTo(6, 4)
    face("up")
end

local function askAide()
    toAide()
    return talk(nil)
end

---------------------------------------------------------------------------
-- Phases
---------------------------------------------------------------------------
local PHASES = {}

local STARTERS = {
    bulbasaur = {species = 1, var = 0, ball = 8, rival = 4, trainer = "TRAINER_RIVAL_OAKS_LAB_CHARMANDER"},
    squirtle = {species = 7, var = 1, ball = 9, rival = 1, trainer = "TRAINER_RIVAL_OAKS_LAB_BULBASAUR"},
    charmander = {species = 4, var = 2, ball = 10, rival = 7, trainer = "TRAINER_RIVAL_OAKS_LAB_SQUIRTLE"},
}
local me = STARTERS[O.starter]
local GIFT_FLAGS = {[1] = "FLAG_EB_OAK_GIFT_BULBASAUR", [4] = "FLAG_EB_OAK_GIFT_CHARMANDER",
    [7] = "FLAG_EB_OAK_GIFT_SQUIRTLE"}

local function flags()
    return string.format("issued:%d delivered:%d gifts:%d%d%d letters:%d", flag("FLAG_EB_GOT_REC_LETTER"),
        flag("FLAG_EB_DELIVERED_REC_LETTER"), flag("FLAG_EB_OAK_GIFT_BULBASAUR"),
        flag("FLAG_EB_OAK_GIFT_CHARMANDER"), flag("FLAG_EB_OAK_GIFT_SQUIRTLE"), letters())
end

-- A new game up to the end of the first rival battle, all with button input
-- after one warp past the walk out of the house.
function PHASES.opening()
    newGame()
    warpTo(M.PALLET_TOWN, 12, 3)
    check(step("up"), "could not walk north")
    step("up") -- Oak stops the player here
    for _ = 1, 400 do
        if map() == M.LAB and idle() and var("VAR_MAP_SCENE_PALLET_TOWN_PROFESSOR_OAKS_LAB") == 2 then break end
        press(B, 30)
    end
    settle()
    same(map(), M.LAB, "map after Oak's walk")
    walkTo(me.ball, 5)
    face("up")
    local chosen = talk(function(n) return n == 1 end) -- take it, no nickname
    same(chosen.offers[1], me.species, "species shown by the ball")
    same(var("VAR_STARTER_MON"), me.var, "VAR_STARTER_MON")
    same(partyCount(), 1, "party size")
    same(speciesAt(partyMon(0)), me.species, "starter in the party")
    log("starter_var", var("VAR_STARTER_MON"))
    log("starter_species", speciesAt(partyMon(0)))

    walkTo(6, 7)
    check(step("down"), "could not reach the rival's trigger")
    for _ = 1, 200 do
        if inBattle() then break end
        press(B, 30)
    end
    check(inBattle(), "the rival battle never started")
    wait(300)
    local trainer, rival = emu:read16(S.gTrainerBattleOpponent_A), speciesAt(S.gEnemyParty)
    log("rival_trainer", trainer)
    log("rival_species", rival)
    same(trainer, C[me.trainer], "rival trainer")
    same(rival, me.rival, "rival's starter")
    for _ = 1, 3000 do
        if not inBattle() and isCb2("CB2_Overworld") then break end
        press(A, 12)
    end
    check(not inBattle(), "the rival battle did not finish")
    finishTalk(nil)
    same(var("VAR_MAP_SCENE_PALLET_TOWN_PROFESSOR_OAKS_LAB"), 4, "lab scene after the battle")
    save()
end

-- 150 caught before the League: the letter stays locked.
function PHASES.locked()
    continueGame()
    same(flag("FLAG_SYS_GAME_CLEAR"), 0, "game clear")
    catchUpTo(150)
    local aide = askAide()
    shot("aide-before-league")
    said(aide, AIDE, "ResearchNotYet")
    same(flags(), "issued:0 delivered:0 gifts:000 letters:0", "quest state")
    toOak()
    local oak = talk(nil)
    said(oak, OAK, "OakBattleMonForItToGrow") -- Oak's usual line at this point
    same(#oak.offers, 0, "gifts offered before the League")
    log("locked_at", caughtCount())
end

local function enterHallOfFame()
    seen = {}
    warpTo(M.HALL_OF_FAME, 5, 12, true)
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

local function fillKeyItems()
    local added = {}
    -- Hoenn key items, then POWDER JAR. 267 is an unused slot.
    for item = 259, 289 do
        local id = item == 289 and 372 or item
        if id ~= 267 and call("AddBagItem", id, 1) & 0xFF == 1 then added[#added + 1] = id end
    end
    local used = 0
    for i = 0, KEY_SLOTS - 1 do
        if keyItemSlot(i) ~= 0 then used = used + 1 end
    end
    same(used, KEY_SLOTS, "Key Items slots in use")
    return added
end

-- After the League: 149, then 150 with a full pocket, then the letter.
function PHASES.quest()
    continueGame()
    enterHallOfFame()
    -- The state a player with this many species would have in the lab.
    call("EnableNationalPokedex")
    call("VarSet", C.VAR_MAP_SCENE_PALLET_TOWN_PROFESSOR_OAKS_LAB, 9)

    toOak()
    local oak = talk(nil)
    check(oak.rated, "Oak did not rate the Pokédex")
    same(#oak.offers, 0, "gifts offered before the letter")
    same(flags(), "issued:0 delivered:0 gifts:000 letters:0", "quest state")

    catchUpTo(149)
    -- A 150th entry that is only seen, and a repeat of one already caught.
    local extra = 300
    call("GetSetPokedexFlag", extra, FLAG_SET_SEEN)
    register(10)
    same(isCaught(extra), 0, "seen-only entry caught")
    same(caughtCount(), 149, "caught with a seen-only entry and a repeat")
    local aide = askAide()
    said(aide, AIDE, "ResearchNotEnough")
    same(bufferedNumber("gStringVar1"), 149, "count the aide reports")
    same(bufferedNumber("gStringVar2"), 150, "requirement the aide reports")
    same(flags(), "issued:0 delivered:0 gifts:000 letters:0", "state at 149")
    log("refused_at", caughtCount())

    register(extra)
    same(caughtCount(), 150, "caught")
    local added = fillKeyItems()
    aide = askAide()
    said(aide, AIDE, "ResearchQualified NoRoomForLetter")
    same(flags(), "issued:0 delivered:0 gifts:000 letters:0", "state with a full pocket")
    check(call("RemoveBagItem", added[1], 1) & 0xFF == 1, "could not free a slot")
    aide = talk(nil)
    said(aide, AIDE, "ResearchQualified ReceivedLetter TakeLetterToOak")
    same(flags(), "issued:1 delivered:0 gifts:000 letters:1", "state after the letter")
    log("awarded_at", caughtCount())
    aide = talk(nil)
    said(aide, AIDE, "TakeLetterToOak")
    same(letters(), 1, "letters after talking again")
    for i = 2, #added do call("RemoveBagItem", added[i], 1) end
    same(letters(), 1, "letters")

    -- The gatehouse is still a way through.
    walkTo(10, 6)
    emu:setKeys(RIGHT)
    waitFor("Route 15", 1200, function() return map() == M.ROUTE15 end)
    emu:setKeys(0)
    wait(60)
    settle()

    -- Where the player would be holding the letter.
    press(START, 40)
    for _ = 1, 10 do
        if emu:read8(S.sStartMenuOrder + emu:read8(S.sStartMenuCursorPos)) == 2 then break end
        press(DOWN, 15)
    end
    press(A, 120)
    press(RIGHT, 60)
    shot("letter-in-bag")
    for _ = 1, 4 do press(B, 90) end
    toOverworld()
    settle()
    save()
end

local function otherSpecies()
    local list = {}
    for _, species in ipairs({1, 4, 7}) do
        if species ~= me.species then list[#list + 1] = species end
    end
    return list
end

local function deliveredState(claimed)
    local bits = ""
    for _, species in ipairs({1, 4, 7}) do
        bits = bits .. ((species == me.species or claimed[species]) and "1" or "0")
    end
    return "issued:1 delivered:1 gifts:" .. bits .. " letters:0"
end

-- Reload with the letter, deliver it, say no to both, save.
function PHASES.deliver()
    continueGame()
    same(flags(), "issued:1 delivered:0 gifts:000 letters:1", "state after reload")
    local aide = askAide()
    said(aide, AIDE, "TakeLetterToOak")
    same(letters(), 1, "letters")
    if O.evolve then -- the opening starter has evolved
        emu:write16(SCRATCH, O.evolve)
        call("SetMonData", partyMon(0), MON_DATA_SPECIES, SCRATCH)
        same(speciesAt(partyMon(0)), O.evolve, "evolved starter")
    elseif O.release then -- or left the party
        call("ZeroPlayerPartyMons")
        call("ScriptGiveMon", 16, 5)
        same(copies(me.species), "0+0", "starter after leaving")
    end
    toOak()
    local oak = talk(function() return false end)
    shot("after-decline")
    said(oak, OAK, "OakReadsLetter OakHasTwoMonForYou OakWillYouTakeMon OakWillYouTakeMon OakMonCanWait")
    same(table.concat(oak.offers, ","), table.concat(otherSpecies(), ","), "gifts offered")
    check(oak.rated, "Oak's usual conversation did not follow")
    same(flags(), deliveredState({}), "state after delivery")
    oak = talk(function() return false end)
    same(table.concat(oak.offers, ","), table.concat(otherSpecies(), ","), "gifts offered again")
    said(oak, OAK, "OakWillYouTakeMon OakWillYouTakeMon OakMonCanWait")
    aide = askAide()
    said(aide, AIDE, "ResearchAccepted")
    same(letters(), 0, "letters after delivery")
    save()
end

local function fillParty()
    for _ = 1, PARTY_SIZE do
        if partyCount() >= PARTY_SIZE then break end
        call("ScriptGiveMon", 16, 5) -- Pidgey
    end
    same(partyCount(), PARTY_SIZE, "party size")
end

local function zero(address, bytes)
    for i = 0, bytes - 4, 4 do emu:write32(address + i, 0) end
end

local function dropLastPartyMon()
    zero(partyMon(PARTY_SIZE - 1), MON)
    emu:write8(S.gPlayerPartyCount, PARTY_SIZE - 1)
end

local function fillPC()
    local source = partyMon(PARTY_SIZE - 1)
    same(speciesAt(source), 16, "PC filler")
    local words = {}
    for i = 0, BOXMON - 4, 4 do words[#words + 1] = emu:read32(source + i) end
    for slot = 0, BOX_SLOTS - 1 do
        if speciesAt(boxMon(slot)) == 0 then
            for i, word in ipairs(words) do emu:write32(boxMon(slot) + 4 * (i - 1), word) end
        end
    end
    local free = 0
    for slot = 0, BOX_SLOTS - 1 do
        if speciesAt(boxMon(slot)) == 0 then free = free + 1 end
    end
    same(free, 0, "free PC slots")
end

-- Talk to Oak and accept only the wanted species.
local function claim(species, nickname)
    local picked = false
    return talk(function()
        if picked then return nickname end
        picked = talkLog.offers[#talkLog.offers] == species
        return picked
    end)
end

-- One gift. O.mode: party, pc, retry_pc or retry_party.
function PHASES.claim()
    continueGame()
    local claimed = {}
    for _, species in ipairs(O.had) do claimed[species] = true end
    same(flags(), deliveredState(claimed), "state after reload")
    for _, species in ipairs(O.had) do same(copies(species) ~= "0+0", true, "earlier gift kept") end
    local pick, mode = O.pick, O.mode
    same(copies(pick), "0+0", "copies before the gift")
    same(isCaught(pick), 0, "gift species caught before")

    if mode == "party" then
        if partyCount() >= PARTY_SIZE then dropLastPartyMon() end
    else
        fillParty()
        if mode == "retry_pc" or mode == "retry_party" then
            fillPC()
        else
            zero(boxMon(137), BOXMON) -- an earlier job may have left the PC full
        end
    end
    local caught = caughtCount()
    local remaining = {}
    for _, species in ipairs(otherSpecies()) do
        if not claimed[species] then remaining[#remaining + 1] = species end
    end
    toOak()
    if mode == "retry_pc" or mode == "retry_party" then
        local oak = claim(pick, false)
        shot("no-room")
        check(sawText(oak, "Text_NoMoreRoomForPokemon"), "no full-storage message: " .. textList(oak))
        same(flags(), deliveredState(claimed), "state after a failed gift")
        same(copies(pick), "0+0", "copies after a failed gift")
        same(isCaught(pick), 0, "caught after a failed gift")
        same(caughtCount(), caught, "caught count after a failed gift")
        if mode == "retry_pc" then zero(boxMon(137), BOXMON) else dropLastPartyMon() end
    end
    local oak = claim(pick, O.nickname)
    shot("claimed")
    claimed[pick] = true
    same(oak.offers[#oak.offers], pick, "last gift offered")
    local wantedOffers = {}
    for _, species in ipairs(remaining) do
        wantedOffers[#wantedOffers + 1] = species
        if species == pick then break end
    end
    same(table.concat(oak.offers, ","), table.concat(wantedOffers, ","), "gifts offered")
    check(sawText(oak, "Text_ReceivedMonFromOak"), "no received message: " .. textList(oak))
    same(oak.named == true, O.nickname == true, "naming screen shown")
    local inParty = mode == "party" or mode == "retry_party"
    same(copies(pick), inParty and "1+0" or "0+1", "gift copies")
    if inParty then
        for i = 0, partyCount() - 1 do
            if speciesAt(partyMon(i)) == pick then same(emu:read8(partyMon(i) + 0x54), 5, "gift level") end
        end
    end
    same(isCaught(pick), 1, "gift species caught")
    same(caughtCount(), caught + 1, "caught count after the gift")
    same(flags(), deliveredState(claimed), "state after the gift")
    local complete = #O.had == 1
    same(sawText(oak, "Text_OakResearchComplete"), complete, "completion line")

    -- Talking again offers only what is left.
    oak = talk(function() return false end)
    local left = {}
    for _, species in ipairs(otherSpecies()) do
        if not claimed[species] then left[#left + 1] = species end
    end
    same(table.concat(oak.offers, ","), table.concat(left, ","), "gifts offered after")
    check(oak.rated, "Oak's usual conversation did not follow")
    local aide = askAide()
    said(aide, AIDE, "ResearchAccepted")
    same(flags(), deliveredState(claimed), "state after the aide")
    log("claimed", pick .. " " .. mode)
    save()
end

-- Reload with both gifts: nothing is left to take, twice over.
function PHASES.done()
    continueGame()
    local claimed = {[1] = true, [4] = true, [7] = true}
    same(flags(), deliveredState(claimed), "state after reload")
    for _ = 1, 2 do
        local aide = askAide()
        said(aide, AIDE, "ResearchAccepted")
        toOak()
        local oak = talk(nil)
        same(#oak.offers, 0, "gifts offered")
        check(oak.rated, "Oak did not rate the Pokédex")
        check(not sawText(oak, "Text_OakWillYouTakeMon"), "Oak offered again")
    end
    same(letters(), 0, "letters")
    for _, species in ipairs(otherSpecies()) do
        local got = copies(species)
        check(got == "1+0" or got == "0+1", "gift copies " .. got)
    end
    local mine = O.evolve or me.species
    local got = copies(mine)
    if O.release then
        same(got, "0+0", "released starter")
    else
        check(got == "1+0", "opening starter " .. got)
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
        log("checks", checks)
        log("done", 1)
    end
end)
