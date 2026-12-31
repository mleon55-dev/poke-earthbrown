
---------------------------------------------------------------------------
-- Nina, the trade-back girl of Lavender Town. run.py splices this after the field helpers of
-- tests/dojohint/dojo_hint_test.lua.
---------------------------------------------------------------------------
-- A function of its own: the helpers and this test together have more locals
-- than one Lua function may.
local function tradeBackTest()
local SCRATCH = 0x0203FE00
local TEXT = "LavenderTown_PokemonCenter_1F_Text_"
local PARTY_MENU_CANCEL = 7
local STARTMENU_POKEMON = 1
local NPC = 6 -- local ID of the girl
local CAMERA = 127 -- local ID of the invisible object the camera follows in a pan
local TRADE_BACK, SIGNATURE = 0x348C, 0x4254
-- Offsets in SaveBlock1.earthBrownTradeBack.
local TRADE_FLAGS, OT_ID, COOLDOWN, PARTNER, TRADE_SIZE = 0x02, 0x6C, 0x70, 0x74, 0xC4
local HAS_OT_ID, STORMED_OFF, APOLOGIZED = 1, 2, 4
local STARTMENU_BAG, KEY_POCKET = 2, 1
local DOOR = "7,8"
local E = O.text -- expected messages, encoded by run.py
local ROUTE5_DAYCARE = 0x3C98
local TRADE = "TradeOffer TradedForHers TakeCareOfEachOther"
local BACK = "ChangedMind GotItBack"
local GONE = "ChangedMind DontHaveThem Tantrum"
local ASK = "WantsReplacement ShowMeReplacement "

---------------------------------------------------------------------------
-- Pokémon records
---------------------------------------------------------------------------
local function mon(slot) return S.gPlayerParty + MON * slot end

local function bytes(address, length)
    local list = {}
    for i = 0, length - 1 do list[#list + 1] = string.format("%02x", emu:read8(address + i)) end
    return table.concat(list)
end

local function writeBytes(address, hex)
    for i = 0, #hex // 2 - 1 do emu:write8(address + i, tonumber(hex:sub(2 * i + 1, 2 * i + 2), 16)) end
end

local function partyBytes() return bytes(S.gPlayerParty, MON * PARTY_SIZE) end

local function partySpecies()
    local list = {}
    for i = 0, partyCount() - 1 do list[#list + 1] = speciesAt(mon(i)) end
    return table.concat(list, " ")
end

-- Every field of a party record, with the encrypted part decrypted and put in
-- order, so two records can be compared field by field.
local function record(address)
    local personality, ot = emu:read32(address), emu:read32(address + 4)
    local order = ORDERS[personality % 24]
    local sub = {}
    for position = 0, 3 do
        local words = {}
        for w = 0, 2 do words[w] = (emu:read32(address + 32 + 12 * position + 4 * w) ~ personality ~ ot) & 0xFFFFFFFF end
        sub[order:sub(position + 1, position + 1)] = words
    end
    local function hex(w) return string.format("%08x%08x%08x", w[0], w[1], w[2]) end
    return {
        personality = personality, otId = ot,
        nickname = bytes(address + 8, 10), language = emu:read8(address + 18), eggFlags = emu:read8(address + 19),
        otName = bytes(address + 20, 7), markings = emu:read8(address + 27), unknown = emu:read16(address + 30),
        species = sub.G[0] & 0xFFFF, item = sub.G[0] >> 16, exp = sub.G[1],
        ppBonusFriendship = sub.G[2] & 0xFFFF, growthFiller = sub.G[2] >> 16,
        friendship = (sub.G[2] >> 8) & 0xFF, metLocation = (sub.M[0] >> 8) & 0xFF,
        movesAndPp = hex(sub.A), evsAndCondition = hex(sub.E), originIvsRibbons = hex(sub.M),
        status = emu:read32(address + 80), level = emu:read8(address + 84), mail = emu:read8(address + 85),
        hp = emu:read16(address + 86), maxHp = emu:read16(address + 88), stats = bytes(address + 90, 10),
    }
end

local function identity(address) return string.format("%08x%08x", emu:read32(address), emu:read32(address + 4)) end

local function unchangedBut(before, after, allowed, what)
    local names = {}
    for name in pairs(before) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
        if not allowed[name] then same(after[name], before[name], what .. " " .. name) end
    end
end

local function put(slot, field, value)
    emu:write32(SCRATCH, value)
    call("SetMonData", mon(slot), C[field], SCRATCH)
end

local function setNickname(slot, codes)
    for i = 0, 10 do emu:write8(SCRATCH + i, codes[i + 1] or 0xFF) end
    call("SetMonData", mon(slot), C.MON_DATA_NICKNAME, SCRATCH)
end

---------------------------------------------------------------------------
-- The pending trade, and where each Pokémon is
---------------------------------------------------------------------------
local function tradeBack() return sb1() + TRADE_BACK end
local function pending() return emu:read16(tradeBack()) == SIGNATURE end
local function keptBytes() return bytes(tradeBack() + 8, MON) end
local function tradeBytes() return bytes(tradeBack(), TRADE_SIZE) end
-- Everything but the wait, which each step changes.
local function tradeData() return bytes(tradeBack(), COOLDOWN) .. bytes(tradeBack() + COOLDOWN + 2, TRADE_SIZE - COOLDOWN - 2) end
local function partnerBytes() return bytes(tradeBack() + PARTNER, BOXMON) end
local function tradeFlags() return emu:read16(tradeBack() + TRADE_FLAGS) end
local function cooldown() return emu:read16(tradeBack() + COOLDOWN) end
local function boxOf(slot) return bytes(mon(slot), BOXMON) end
local NO_PARTNER = string.rep("00", BOXMON)

local function nothingPending(what)
    same(bytes(tradeBack(), PARTNER), string.rep("00", PARTNER), "pending trade " .. what)
end

-- How many times the Pokémon with this personality and OT ID exists, in the
-- party, the PC, both Day Cares and the girl's keeping.
local function copiesOf(id)
    local total = 0
    local function look(address)
        if identity(address) == id and speciesAt(address) ~= 0 then total = total + 1 end
    end
    for i = 0, partyCount() - 1 do look(mon(i)) end
    local box = emu:read32(S.gPokemonStoragePtr) + 4
    for i = 0, BOX_SLOTS - 1 do look(box + BOXMON * i) end
    for i = 0, 1 do look(sb1() + 0x2F80 + 0x8C * i) end
    look(sb1() + ROUTE5_DAYCARE)
    if pending() then look(tradeBack() + 8) end
    look(tradeBack() + PARTNER)
    return total
end

-- A name field up to its terminator.
local function name(field)
    for i = 1, #field, 2 do
        if field:sub(i, i + 1) == "ff" then return field:sub(1, i - 1) end
    end
    return field
end

local function nickname(address) return name(record(address).nickname) end

local function partnerNickname(partner)
    if partner == NO_PARTNER then return E.biscuit end
    writeBytes(SCRATCH, partner)
    return name(bytes(SCRATCH + 8, 10))
end

-- The message now on screen, as the game expanded it.
local function message()
    local list = {}
    for i = 0, 299 do
        local c = emu:read8(S.gStringVar4 + i)
        if c == 0xFF then break end
        list[#list + 1] = string.format("%02x", c)
    end
    return table.concat(list)
end

local function girl()
    for _, o in ipairs(objects()) do
        if o.id == NPC then return o end
    end
end

local function graphicsOfGirl()
    for i = 0, 15 do
        local o = S.gObjectEvents + 0x24 * i
        if emu:read32(o) & 1 == 1 and emu:read8(o + 8) == NPC then return emu:read8(o + 5) end
    end
end

---------------------------------------------------------------------------
-- Watching the service
---------------------------------------------------------------------------
local scenes, partyAsks = {}, 0
local npcMoves, npcPath, overlaps, watchNpc = {}, {}, 0, false
local asserts = {}
local described -- the last text of the Bag's description window

local function hookService()
    emu:setBreakpoint(function()
        local slot = (emu:readRegister("r0") - S.gPlayerParty) // MON
        scenes[#scenes + 1] = {
            slot = slot, target = emu:readRegister("r1") & 0xFFFF, canStop = emu:readRegister("r2") & 0xFF,
            partyId = emu:readRegister("r3") & 0xFF, bytes = partyBytes(), mon = bytes(S.gPlayerParty + MON * slot, MON),
            record = record(S.gPlayerParty + MON * slot), kept = pending(),
        }
    end, S.EvolutionScene)
    emu:setBreakpoint(function()
        local address = emu:readRegister("r0")
        -- Only questions about the party itself: the check asks about a copy.
        if emu:readRegister("r1") == C.EVO_MODE_TRADE and address >= S.gPlayerParty
            and address < S.gPlayerParty + MON * PARTY_SIZE then
            partyAsks = partyAsks + 1
        end
    end, S.GetEvolutionTargetSpecies)
    if S.BagPrintTextOnWindow then
        emu:setBreakpoint(function()
            if emu:readRegister("r0") & 0xFF ~= 1 then return end -- the description window
            local address, list = emu:readRegister("r2"), {}
            for i = 0, 199 do
                local c = emu:read8(address + i)
                if c == 0xFF then break end
                list[#list + 1] = string.format("%02x", c)
            end
            described = table.concat(list)
        end, S.BagPrintTextOnWindow)
    end
    emu:setBreakpoint(function()
        local file, address = {}, emu:readRegister("r0")
        for i = 0, 79 do
            local c = emu:read8(address + i)
            if c == 0 then break end
            file[#file + 1] = string.char(c)
        end
        asserts[#asserts + 1] = {file = table.concat(file), line = emu:readRegister("r1"), stop = emu:readRegister("r3")}
        log("assert_file", asserts[#asserts].file)
        log("assert_line", asserts[#asserts].line)
        log("assert_stop", asserts[#asserts].stop)
    end, S.AGBAssert)
    callbacks:add("frame", function()
        if not watchNpc then return end
        local hers, others = nil, {}
        for i = 0, 15 do
            local o = S.gObjectEvents + 0x24 * i
            if emu:read32(o) & 1 == 1 and emu:read8(o + 8) ~= CAMERA then
                local tile = (s16(o + 0x10) - MAP_OFFSET) .. "," .. (s16(o + 0x12) - MAP_OFFSET)
                if emu:read8(o + 8) == NPC and emu:read32(o) & 0x10000 == 0 then
                    hers = tile
                    npcMoves[emu:read8(o + 0x1C)] = true
                else
                    others[tile] = true
                end
            end
        end
        if hers then
            if npcPath[#npcPath] ~= hers then npcPath[#npcPath + 1] = hers end
            if others[hers] then overlaps = overlaps + 1 end
        end
    end)
end

local function lines()
    local got = {}
    for _, name in ipairs(talkLog.texts) do
        if name:sub(1, #TEXT) == TEXT then got[#got + 1] = name:sub(#TEXT + 1) end
    end
    return table.concat(got, " ")
end

local function lineShown(name)
    for _, text in ipairs(talkLog.texts) do
        if text == TEXT .. name then return true end
    end
    return false
end

local function count(item) return call("BagGetQuantityByItemId", C[item]) & 0xFFFF end

-- How often she has stormed off, from the two flags, and her notes in the Bag.
local function tier() return flag("FLAG_EB_NINA_TIER_LOW") + 2 * flag("FLAG_EB_NINA_TIER_HIGH") end
local function noteCount() return count("ITEM_SHAME_NOTE") end
local function fullWait(level) return C.EB_TRADE_COOLDOWN_STEPS << (level - 1) end
-- The item IDs: quantities are encrypted with a key that changes with the map.
local function keySlots()
    local list = {}
    for i = 0, KEY_SLOTS - 1 do list[#list + 1] = emu:read16(sb1() + KEY_ITEMS + 4 * i) end
    return table.concat(list, " ")
end

local function startMenu(entry)
    press(START, 40)
    for _ = 1, 10 do
        if emu:read8(S.sStartMenuOrder + emu:read8(S.sStartMenuCursorPos)) == entry then break end
        press(DOWN, 15)
    end
    same(emu:read8(S.sStartMenuOrder + emu:read8(S.sStartMenuCursorPos)), entry, "Start menu entry")
    press(A, 60)
end

-- Open the Bag with button input, put the cursor on her note and check what the
-- description window printed.
local function readNote(level, picture)
    described = nil
    startMenu(STARTMENU_BAG)
    waitFor("the Bag", 900, function() return isCb2("CB2_BagMenuRun") end)
    wait(120)
    for _ = 1, 3 do
        if emu:read16(S.gBagMenuState + 6) == KEY_POCKET then break end
        press(RIGHT, 120)
    end
    same(emu:read16(S.gBagMenuState + 6), KEY_POCKET, "Bag pocket")
    local index
    for i = 0, KEY_SLOTS - 1 do
        if emu:read16(sb1() + KEY_ITEMS + 4 * i) == C.ITEM_SHAME_NOTE then index = i break end
    end
    check(index ~= nil, "no note in the Key Items pocket")
    for _ = 1, KEY_SLOTS + 1 do press(UP, 10) end
    for _ = 1, index do press(DOWN, 20) end
    wait(120)
    same(described, E["note" .. level], "the note's description")
    shot(picture)
    dismiss()
    same(isCb2("CB2_Overworld"), true, "in the field after the Bag")
end

local function caught(species)
    return call("GetSetPokedexFlag", call("SpeciesToNationalPokedexNum", C[species]) & 0xFFFF, 1) & 0xFF
end

---------------------------------------------------------------------------
-- Talking to the NPC with button input
---------------------------------------------------------------------------
local function goToNpc()
    walkTo(2, 5)
    face("up")
end

local function pressUntil(what, predicate)
    for _ = 1, 200 do
        if predicate() then return end
        press(A, 40)
    end
    check(false, "timed out pressing A until " .. what)
end

local function answerYesNo(yes, picture)
    pressUntil("a yes/no box", function() return yesNoOpen end)
    yesNoOpen = false
    wait(40)
    if picture then shot(picture) end
    press(yes and A or B, 40)
end

local function begin()
    resetTalk()
    press(A, 30)
    check(not idle(), "the NPC did not answer")
end

-- Talk, answer the yes/no boxes in order, and read to the end.
local function converse(answers, expected, what)
    scenes, partyAsks = {}, 0
    talk(answers)
    same(lines(), expected, "lines " .. what)
end

local function choose(slot)
    for _ = 1, slot do press(DOWN, 20) end
    same(emu:read8(S.gPartyMenu + 9), slot, "party menu cursor")
    press(A, 10)
    waitFor("the field", 900, function() return isCb2("CB2_Overworld") end)
    wait(90)
end

-- Something was said, and nothing else happened.
local function unchanged(party, trade, what)
    same(#scenes, 0, "evolution scenes " .. what)
    same(partyAsks, 0, "trade evolution asked of the party " .. what)
    same(partyBytes(), party, "party " .. what)
    same(tradeBytes(), trade, "kept record " .. what)
end

-- Talk and check that nothing changes.
local function converseNoChange(answers, expected, what, picture)
    local party, trade = partyBytes(), tradeBytes()
    if picture then
        scenes, partyAsks = {}, 0
        begin()
        waitFor("the message", 600, function() return lineShown(expected:match("^%S+")) end)
        wait(200)
        shot(picture)
        finishTalk(answers)
        same(lines(), expected, "lines " .. what)
    else
        converse(answers, expected, what)
    end
    unchanged(party, trade, what)
end

-- Say yes to her offer and check the exchange. partner is the box record she
-- keeps, or NO_PARTNER for the first time, when she offers Biscuit.
local function firstTrade(what, picture, partner)
    partner = partner or NO_PARTNER
    local original, members = bytes(mon(0), MON), partyCount()
    local rest = partyBytes():sub(MON * 2 + 1)
    local lead, id = nickname(mon(0)), identity(mon(0))
    scenes, partyAsks = {}, 0
    nothingPending("before " .. what)
    same(partnerBytes(), partner, "her partner before " .. what)
    begin()
    pressUntil("the offer", function() return yesNoOpen end)
    wait(60)
    same(message(), E.hey .. lead .. E.looks .. partnerNickname(partner) .. E.question, "the offer " .. what)
    if picture then shot(picture .. "-offer") end
    yesNoOpen = false
    press(A, 60)
    pressUntil("the trade message", function() return lineShown("TradedForHers") end)
    wait(150)
    if picture then shot(picture .. "-traded") end
    finishTalk(nil)
    same(lines(), TRADE, "lines " .. what)
    same(#scenes, 0, "evolution scenes on the first trade")
    same(partyAsks, 0, "trade evolution asked of the party on the first trade")

    same(pending(), true, "a trade is pending")
    same(keptBytes(), original, "the kept Pokémon")
    same(partnerBytes(), NO_PARTNER, "a partner left with her")
    same(tradeFlags(), HAS_OT_ID, "trade flags")
    same(cooldown(), 0, "wait")
    same(partyCount(), members, "party size")
    same(partyBytes():sub(MON * 2 + 1), rest, "the rest of the party")
    local hers = record(mon(0))
    if partner == NO_PARTNER then
        same(hers.species, C.EB_TRADE_SPECIES, "species received")
        same(hers.level, C.EB_TRADE_LEVEL, "level received")
        same(hers.otId, C.EB_TRADE_OT_ID, "OT ID received")
        same(name(hers.otName), E[O.trader or "nina"], "OT name received")
        same(name(hers.nickname), E.biscuit, "nickname received")
        same(hers.metLocation, 0xFE, "met location received")
        same(hers.item, 0, "item received")
    else
        same(boxOf(0), partner, "the very partner she kept")
    end
    same(emu:read32(tradeBack() + 4), hers.personality, "remembered personality")
    same(emu:read32(tradeBack() + OT_ID), hers.otId, "remembered OT ID")
    check(hers.hp > 0 and hers.hp == hers.maxHp and hers.status == 0, "the received Pokémon is not healthy")
    same(call("GetSetPokedexFlag", call("SpeciesToNationalPokedexNum", hers.species) & 0xFFFF, 1) & 0xFF, 1,
        "caught in the Pokédex")
    same(copiesOf(id), 1, "copies of the player's Pokémon")
    same(copiesOf(identity(mon(0))), 1, "copies of hers")
    return original, id, identity(mon(0))
end

-- Drive a started evolution scene back to the field. Returns the scene seen.
local function watchScene(picture, holdB)
    same(#scenes, 1, "evolution scenes")
    local scene = scenes[1]
    waitFor("the evolution scene", 600, function() return isCb2("CB2_EvolutionSceneUpdate") end)
    wait(240)
    if picture then shot(picture .. "-scene") end
    if holdB then
        emu:setKeys(B)
        wait(1500)
        emu:setKeys(0)
        wait(30)
    end
    local pictured = false
    for _ = 1, 400 do
        if isCb2("CB2_Overworld") then break end
        if picture and not pictured and record(mon(scene.slot)).species == scene.target then
            pictured = true
            wait(200)
            shot(picture .. "-evolved")
        end
        press(A, 40)
    end
    check(isCb2("CB2_Overworld"), "the game did not return to the field")
    wait(90)
    finishTalk(nil)
    return scene
end

-- From a "yes, give it back" already pressed: check the handback and whatever
-- follows. original is the record the girl kept, given the box record handed to
-- her; reason is the line that explains a blocked evolution, or nil for one that
-- evolves.
local function handback(slot, original, id, given, reason, picture, holdB)
    local members = partyCount()
    local others = partyBytes()
    local function outside(all)
        return all:sub(1, slot * MON * 2) .. all:sub((slot + 1) * MON * 2 + 1)
    end
    local before
    writeBytes(SCRATCH, original)
    before = record(SCRATCH)
    local pictured = false
    for _ = 1, 200 do
        if #scenes > 0 or (reason and lineShown(reason)) then break end
        if lineShown("GotItBack") and not pictured then
            pictured = true
            wait(120)
            check(message():find(name(before.nickname), 1, true), "the message does not name the returned Pokémon")
            if picture then shot(picture .. "-got-back") end
        end
        press(A, 30)
    end
    check(pictured, "the Pokémon was not handed back before what followed")
    same(pending(), false, "a trade is still pending")
    nothingPending("after the handback")
    same(cooldown(), 0, "wait after the handback")
    same(partnerBytes(), given, "her partner after the handback")
    same(partyCount(), members, "party size")
    same(outside(partyBytes()), outside(others), "the rest of the party")
    if reason then
        wait(200)
        if picture then shot(picture .. "-stayed") end
        finishTalk(nil)
        same(#scenes, 0, "evolution scenes")
        same(partyAsks, 0, "trade evolution asked of the party")
        same(bytes(mon(slot), MON), original, "the returned Pokémon")
        same(copiesOf(id), 1, "copies of the player's Pokémon")
        return
    end
    local scene = scenes[1]
    same(scene.slot, slot, "slot evolving")
    same(scene.partyId, slot, "party ID given to the scene")
    same(scene.canStop, 0, "the scene can be stopped")
    same(scene.kept, false, "still pending when the scene starts")
    -- The kept record itself, less only an item the evolution has used up.
    local used = before.item ~= scene.record.item
    if used then
        unchangedBut(before, scene.record, {item = true}, "as the scene starts:")
    else
        same(scene.mon, original, "record as the scene starts")
    end
    watchScene(picture, holdB)
    check(lineShown("ChangedByTheTrade"), "the script did not resume")
    local after = record(mon(slot))
    same(after.species, scene.target, "evolved species")
    check(after.species ~= before.species, "it did not evolve")
    local changes = {species = true, hp = true, maxHp = true, stats = true, nickname = true, item = used}
    unchangedBut(before, after, changes, "after evolving:")
    -- A default nickname follows the species, as in any evolution.
    check(after.maxHp > before.maxHp, "maximum HP was not recalculated")
    same(after.maxHp - after.hp, before.maxHp - before.hp, "damage taken")
    same(partyAsks, 1, "trade evolution asked of the party")
    same(copiesOf(id), 1, "copies of the player's Pokémon")
    return before, after, scene
end

-- Say yes to trading back her partner, which is in the given slot.
local function tradeHerBack(slot, original, id, hers, reason, picture, holdB, question)
    scenes, partyAsks = {}, 0
    same(identity(mon(slot)), hers, "her partner's slot")
    local given = boxOf(slot)
    begin()
    pressUntil("the question", function() return yesNoOpen end)
    wait(60)
    if not question then same(message(), E.changed, "what she says") end
    answerYesNo(true, picture and picture .. "-changed-mind")
    local a, b, c = handback(slot, original, id, given, reason, picture, holdB)
    local back = (question or "ChangedMind") .. " GotItBack "
    same(lines(), back .. (reason or "ChangedByTheTrade"), "lines when trading back")
    same(copiesOf(hers), 1, "copies of hers, which she keeps")
    return a, b, c
end

---------------------------------------------------------------------------
-- The PC, with button input
---------------------------------------------------------------------------
local pcOpened = false

local function openStorage(option)
    walkTo(11, 2)
    face("up")
    resetTalk()
    pcOpened = false
    press(A, 60)
    for _ = 1, 20 do
        if pcOpened then break end
        press(A, 90)
    end
    check(pcOpened, "the storage system menu did not open")
    wait(90)
    for _ = 1, option do press(DOWN, 30) end
    press(A, 60)
    waitFor("the storage screen", 900, function() return isCb2("CB2_PokeStorage") end)
    wait(240)
end

-- B leaves the box, the storage menu and then the PC.
local function leaveStorage(picture)
    if picture then shot(picture) end
    dismiss()
    same(isCb2("CB2_Overworld"), true, "in the field after the PC")
end

local function deposit(slot)
    local members = partyCount()
    openStorage(1)
    for _ = 1, slot do press(DOWN, 30) end
    press(A, 60) -- the Pokémon's menu
    press(A, 90) -- STORE
    press(A, 180) -- the first box
    leaveStorage("deposited")
    -- The party is counted again when the storage screen closes.
    same(partyCount(), members - 1, "party size after depositing")
end

local function withdrawFirst()
    local members = partyCount()
    openStorage(0)
    press(A, 60)
    press(A, 240) -- WITHDRAW
    leaveStorage("withdrawn")
    same(partyCount(), members + 1, "party size after withdrawing")
end

local function release(slot, picture)
    local members = partyCount()
    openStorage(1)
    for _ = 1, slot do press(DOWN, 30) end
    press(A, 60)
    for _ = 1, 3 do press(DOWN, 20) end -- RELEASE
    press(A, 60)
    press(UP, 30) -- the box starts on NO
    press(A, 240)
    shot(picture)
    press(A, 120) -- "was released"
    press(A, 240) -- "Bye-bye"
    leaveStorage(nil)
    same(partyCount(), members - 1, "party size after releasing")
end

---------------------------------------------------------------------------
-- Fixtures
---------------------------------------------------------------------------
local function start(nationalDex)
    newGame()
    if nationalDex then call("EnableNationalPokedex") end
    call("FlagSet", C.FLAG_SYS_POKEMON_GET) -- for POKéMON in the Start menu
    call("ZeroPlayerPartyMons")
end

local function give(species, level, item)
    call("ScriptGiveMon", C[species], level, item and C[item] or 0)
end

local function arrive()
    warpTo(M.LAV, 7, 7)
end

-- Damage, a status, friendship, markings and EVs that must come through.
local function mark(slot)
    put(slot, "MON_DATA_FRIENDSHIP", 181)
    put(slot, "MON_DATA_MARKINGS", 5)
    put(slot, "MON_DATA_HP_EV", 40)
    put(slot, "MON_DATA_SPEED_EV", 84)
    call("CalculateMonStats", mon(slot))
    put(slot, "MON_DATA_HP", record(mon(slot)).maxHp - 7)
    put(slot, "MON_DATA_STATUS", 8) -- poisoned
end

local function swapSlots(a, b)
    local first, second = bytes(mon(a), MON), bytes(mon(b), MON)
    writeBytes(mon(a), second)
    writeBytes(mon(b), first)
end

local function removeSlot(slot)
    for i = slot, PARTY_SIZE - 2 do writeBytes(mon(i), bytes(mon(i + 1), MON)) end
    writeBytes(mon(PARTY_SIZE - 1), string.rep("00", MON))
    emu:write8(S.gPlayerPartyCount, partyCount() - 1)
end

local ROCKY = {0xCC, 0xC9, 0xBD, 0xC5, 0xD3}
local PEPPER = {0xCA, 0xBF, 0xCA, 0xCA, 0xBF, 0xCC}
local P = CFG.prev

-- What a later job needs to know about a pending trade.
local function logPending(original, id, hers)
    log("original", original)
    log("id", id)
    log("hers", hers)
    log("herRecord", bytes(mon(0), MON))
end

local PHASES = {}

-- The offer names the lead, the player reorders from the Start menu and then
-- trades; declining and repeating change nothing. Saved twice while pending.
function PHASES.trade()
    start(true)
    give("SPECIES_PIDGEY", 12)
    give("SPECIES_KADABRA", 40)
    give("SPECIES_PIDGEY", 14)
    mark(1)
    arrive()
    shot("room")
    same(graphicsOfGirl(), C.OBJ_EVENT_GFX_LITTLE_GIRL, "her sprite")
    goToNpc()
    shot("beside-npc")
    local party, trade = partyBytes(), tradeBytes()
    begin()
    pressUntil("the offer", function() return yesNoOpen end)
    wait(60)
    same(message(), E.hey .. nickname(mon(0)) .. E.looks .. E.biscuit .. E.question, "the offer for the Pidgey")
    yesNoOpen = false
    press(B, 40)
    finishTalk(nil)
    same(lines(), "TradeOffer TradeOfferDeclined", "lines when the offer is declined")
    unchanged(party, trade, "after declining")

    -- Swap the first two from the party menu.
    local first, second = bytes(mon(0), MON), bytes(mon(1), MON)
    press(START, 40)
    for _ = 1, 10 do
        if emu:read8(S.sStartMenuOrder + emu:read8(S.sStartMenuCursorPos)) == STARTMENU_POKEMON then break end
        press(DOWN, 15)
    end
    same(emu:read8(S.sStartMenuOrder + emu:read8(S.sStartMenuCursorPos)), STARTMENU_POKEMON, "Start menu entry")
    press(A, 60)
    waitFor("the party menu", 900, function() return isCb2("CB2_UpdatePartyMenu") end)
    wait(120)
    press(A, 60)    -- the Pidgey
    press(DOWN, 30) -- SWITCH
    press(A, 60)
    press(DOWN, 30)
    press(A, 180)
    shot("reordered")
    dismiss()
    same(bytes(mon(0), MON), second, "new lead")
    same(bytes(mon(1), MON), first, "old lead")

    goToNpc()
    party = partyBytes()
    begin()
    pressUntil("the offer", function() return yesNoOpen end)
    wait(60)
    same(message(), E.hey .. nickname(mon(0)) .. E.looks .. E.biscuit .. E.question, "the offer for the Kadabra")
    shot("offer-kadabra")
    yesNoOpen = false
    press(B, 40)
    finishTalk(nil)
    unchanged(party, trade, "after declining again")

    local original, id, hers = firstTrade("on the first trade", "kadabra")
    for i = 1, 3 do
        converseNoChange(false, "ChangedMind TradeBackDeclined", "declining the trade back " .. i)
    end
    same(copiesOf(id), 1, "copies of the player's Pokémon")
    same(copiesOf(hers), 1, "copies of hers")
    save()
    save() -- both rotating slots now hold the pending trade
    logPending(original, id, hers)
end

-- Continue with the trade pending, trade back, and evolve while holding B.
function PHASES.tradeReload()
    continueGame()
    same(pending(), true, "pending after Continue")
    same(keptBytes(), P.original, "the kept Pokémon after Continue")
    same(bytes(mon(0), MON), P.herRecord, "her Pokémon after Continue")
    same(name(record(mon(0)).otName), E.nina, "her Pokémon's OT after Continue")
    goToNpc()
    converseNoChange(false, "ChangedMind TradeBackDeclined", "declining after Continue", "changed-mind")
    local before, after = tradeHerBack(0, P.original, P.id, P.hers, nil, "kadabra", true)
    same(after.species, C.SPECIES_ALAKAZAM, "evolved species")
    check(after.nickname ~= before.nickname, "the default nickname did not change")
    same(caught("SPECIES_ALAKAZAM"), 1, "Alakazam caught in the Pokédex")
    save()
    log("partner", partnerBytes())
    log("evolved", bytes(mon(0), MON))
    log("original", P.original) -- for the older slot, which is still pending
    log("herRecord", P.herRecord)
    log("id", P.id)
    log("hers", P.hers)
end

-- Continue after the evolution, then trade the same Pokémon again: she offers
-- the partner she got back, with whatever it gained while the player had it.
function PHASES.repeated()
    continueGame()
    same(bytes(mon(0), MON), P.evolved, "the evolved Pokémon after Continue")
    nothingPending("after Continue")
    same(partnerBytes(), P.partner, "her partner after Continue")
    same(copiesOf(P.id), 1, "copies of the player's Pokémon")
    same(copiesOf(P.hers), 1, "copies of her partner")
    goToNpc()
    converseNoChange(false, "TradeOffer TradeOfferDeclined", "offering again")
    local original, id, hers = firstTrade("on the second trade", nil, P.partner)
    same(hers, P.hers, "the partner offered again")

    put(0, "MON_DATA_EXP", 27000) -- level 30
    setNickname(0, PEPPER)
    call("CalculateMonStats", mon(0))
    local grown = boxOf(0)
    tradeHerBack(0, original, id, hers, "ThankYou", "alakazam", false)
    same(partyCount(), 3, "party size")
    original, id, hers = firstTrade("on the third trade", "pepper", grown)
    same(record(mon(0)).level, 30, "her partner's level")

    put(0, "MON_DATA_SPECIES", C.SPECIES_PERSIAN) -- as evolving would have
    call("CalculateMonStats", mon(0))
    local evolved = boxOf(0)
    tradeHerBack(0, original, id, hers, "ThankYou", nil, false)
    original, id, hers = firstTrade("on the fourth trade", nil, evolved)
    same(speciesAt(mon(0)), C.SPECIES_PERSIAN, "her partner's species")
    tradeHerBack(0, original, id, hers, "ThankYou", nil, false)
    save()
end

-- A held-item trade: one of two Onix holding a Metal Coat, a third Coat in the
-- Bag, and a nickname that must stay. Her Meowth is leveled up before saving.
function PHASES.item()
    start(true)
    give("SPECIES_ONIX", 30, "ITEM_METAL_COAT")
    give("SPECIES_PIDGEY", 12)
    give("SPECIES_ONIX", 25, "ITEM_METAL_COAT")
    setNickname(0, ROCKY)
    mark(0)
    call("AddBagItem", C.ITEM_METAL_COAT, 1)
    arrive()
    goToNpc()
    local original, id, hers = firstTrade("on the first trade", "onix")
    put(0, "MON_DATA_EXP", 27000) -- level 30
    put(0, "MON_DATA_SPECIES", C.SPECIES_PERSIAN) -- as leveling would have
    call("CalculateMonStats", mon(0))
    check(record(mon(0)).level > C.EB_TRADE_LEVEL, "her Pokémon did not gain levels")
    same(count("ITEM_METAL_COAT"), 1, "Metal Coats in the Bag")
    save()
    logPending(original, id, hers)
end

function PHASES.itemReload()
    continueGame()
    same(keptBytes(), P.original, "the kept Pokémon after Continue")
    same(bytes(mon(0), MON), P.herRecord, "her leveled Pokémon after Continue")
    check(record(mon(0)).level > C.EB_TRADE_LEVEL, "her Pokémon's level")
    same(speciesAt(mon(0)), C.SPECIES_PERSIAN, "her Pokémon's species")
    goToNpc()
    local other = bytes(mon(2), MON)
    local before, after, scene = tradeHerBack(0, P.original, P.id, P.hers, nil, "onix", false)
    same(scene.record.item, 0, "held item as the scene starts")
    same(before.item, C.ITEM_METAL_COAT, "item held before")
    same(after.species, C.SPECIES_STEELIX, "evolved species")
    same(after.nickname, before.nickname, "a chosen nickname")
    same(after.item, 0, "item held after")
    same(bytes(mon(2), MON), other, "the other Onix")
    same(count("ITEM_METAL_COAT"), 1, "Metal Coats in the Bag")
    save()
    log("evolved", bytes(mon(0), MON))
    log("partner", partnerBytes())
    log("id", P.id)
end

function PHASES.itemFinal()
    continueGame()
    same(bytes(mon(0), MON), P.evolved, "Steelix after Continue")
    nothingPending("after Continue")
    same(copiesOf(P.id), 1, "copies of the player's Pokémon")
    same(record(mon(2)).item, C.ITEM_METAL_COAT, "the other Onix's Metal Coat")
    same(count("ITEM_METAL_COAT"), 1, "Metal Coats in the Bag")
    goToNpc()
    local original, id, hers = firstTrade("with the Persian on offer", nil, P.partner)
    same(speciesAt(mon(0)), C.SPECIES_PERSIAN, "her partner's species")
    tradeHerBack(0, original, id, hers, "ThankYou", nil, false)
end

-- Every blocked evolution still hands the Pokémon back, byte for byte.
function PHASES.blocked()
    start(false)
    give("SPECIES_ONIX", 30, "ITEM_METAL_COAT")
    give("SPECIES_KADABRA", 40, "ITEM_EVERSTONE")
    give("SPECIES_ONIX", 25)
    give("SPECIES_CLAMPERL", 20)
    give("SPECIES_PIDGEY", 12)
    mark(0)
    arrive()
    goToNpc()
    local partner, first = nil, nil
    local function round(reason, picture)
        local original, id, hers = firstTrade("before " .. reason, nil, partner)
        first = first or hers
        same(hers, first, "her partner this time")
        tradeHerBack(0, original, id, hers, reason, picture, false)
        partner = partnerBytes()
    end
    round("NeedsNationalDex", "nodex")
    same(record(mon(0)).item, C.ITEM_METAL_COAT, "the Metal Coat")
    swapSlots(0, 1)
    round("HeldOnToEverstone", "everstone")
    same(record(mon(0)).item, C.ITEM_EVERSTONE, "the Everstone")
    call("EnableNationalPokedex")
    swapSlots(0, 2)
    round("NeedsItem", "needs-item")
    swapSlots(0, 3)
    round("NeedsEitherItem", "either-item")
    swapSlots(0, 4)
    round("ThankYou", "not-by-trade")
    save()
end

-- Leads that cannot be traded.
function PHASES.gates()
    start(true)
    call("ScriptGiveEgg", C.SPECIES_MACHOKE)
    give("SPECIES_KADABRA", 40)
    give("SPECIES_MACHOKE", 30, "ITEM_ORANGE_MAIL")
    give("SPECIES_PIDGEY", 12)
    put(3, "MON_DATA_HP", 0)
    arrive()
    goToNpc()
    nothingPending("at the start")
    converseNoChange(nil, "TradeLeadEgg", "with an Egg in front", "egg")
    swapSlots(0, 2)
    converseNoChange(nil, "TradeLeadMail", "with Mail in front", "mail")
    swapSlots(0, 3)
    converseNoChange(nil, "TradeLeadFainted", "with a fainted lead", "fainted")
    nothingPending("at the end")
    same(partnerBytes(), NO_PARTNER, "a partner kept")
end

-- Her Pokémon in the PC, holding an item and in the Day Care.
function PHASES.pc()
    start(true)
    give("SPECIES_KADABRA", 40)
    give("SPECIES_PIDGEY", 12)
    give("SPECIES_PIDGEY", 14)
    arrive()
    goToNpc()
    local original, id, hers = firstTrade("on the first trade", nil)
    deposit(0)
    same(copiesOf(hers), 1, "copies of hers in the PC")
    goToNpc()
    converseNoChange(nil, "PartnerIsInPC", "with hers in the PC", "in-pc")
    converseNoChange(nil, "PartnerIsInPC", "asked again")
    save()
    log("original", original)
    log("id", id)
    log("hers", hers)
end

function PHASES.pcReload()
    continueGame()
    same(keptBytes(), P.original, "the kept Pokémon after Continue")
    goToNpc()
    converseNoChange(nil, "PartnerIsInPC", "with hers in the PC after Continue")
    withdrawFirst()
    local slot = partyCount() - 1
    same(identity(mon(slot)), P.hers, "her Pokémon after withdrawing")
    goToNpc()

    put(slot, "MON_DATA_HELD_ITEM", C.ITEM_METAL_COAT)
    converseNoChange(nil, "PartnerIsHolding", "with hers holding an item", "holding")
    put(slot, "MON_DATA_HELD_ITEM", 0)

    -- In the Route 5 Day Care.
    local herRecord = bytes(mon(slot), MON)
    writeBytes(sb1() + ROUTE5_DAYCARE, herRecord:sub(1, BOXMON * 2))
    removeSlot(slot)
    converseNoChange(nil, "PartnerIsInDaycare", "with hers in the Day Care", "daycare")
    writeBytes(sb1() + ROUTE5_DAYCARE, string.rep("00", BOXMON))
    writeBytes(mon(slot), herRecord)
    emu:write8(S.gPlayerPartyCount, slot + 1)

    -- Neither the PC nor the Day Care counts as missing.
    same(tradeFlags(), HAS_OT_ID, "trade flags")
    same(cooldown(), 0, "wait")
    same(tier(), 0, "tier")
    same(noteCount(), 0, "notes")
    check(girl() ~= nil, "she left")

    -- Her partner is last now, so the player's own comes back to that slot.
    local _, after = tradeHerBack(slot, P.original, P.id, P.hers, nil, "last-slot", false)
    same(after.species, C.SPECIES_ALAKAZAM, "evolved species")
    save()
end

local SPOTS = {
    {x = 2, y = 5, face = "up", free = "right"},
    {x = 3, y = 4, face = "left", free = "right"},
    {x = 2, y = 3, face = "down", free = "right"},
    {x = 1, y = 4, face = "right", free = "left"},
}

local function goTo(spot)
    walkTo(spot.x, spot.y)
    face(spot.face)
end

local function girlAway(what)
    same(girl(), nil, "the girl " .. what)
end

-- Press A toward her empty place. A short press turns without stepping.
local function talkToNobody(what)
    walkTo(2, 5)
    emu:setKeys(UP)
    wait(2)
    emu:setKeys(0)
    wait(30)
    same(at(), "2,5", "the player's place " .. what)
    resetTalk()
    press(A, 60)
    check(idle(), "something answered " .. what)
    same(#talkLog.texts, 0, "messages " .. what)
end

-- Talk to her without her partner anywhere, and watch her cry and leave. opts:
-- flags the trade should have after, level the tier, noRoom for a full pocket,
-- stays for an exit that cannot run.
local function tantrum(spot, picture, opts)
    opts = opts or {}
    local level = opts.level or 1
    local note = opts.noRoom and "NoRoomForNote" or "GotShameNote"
    local party, kept = partyBytes(), keptBytes()
    local beside = at()
    check(girl() ~= nil, "she is not there")
    scenes, partyAsks = {}, 0
    npcMoves, npcPath, overlaps, watchNpc = {}, {}, 0, true
    begin()
    waitFor("what she says", 900, function() return lineShown("ChangedMind") end)
    wait(300) -- let the page finish printing
    same(message(), E.changed, "what she says")
    check(not yesNoOpen, "she asked a yes or no question")
    if picture then shot(picture .. "-asks") end
    press(A, 40)
    waitFor("her dismay", 900, function() return lineShown("DontHaveThem") end)
    wait(300)
    same(message(), E.dont, "her dismay")
    if picture then shot(picture .. "-dismay-1") end
    press(A, 300)
    if picture then shot(picture .. "-dismay-2") end
    press(A, 40)
    waitFor("the tantrum", 900, function() return lineShown("Tantrum") end)
    local stomped = npcMoves[C["MOVEMENT_ACTION_WALK_IN_PLACE_FASTER_" .. ({
        up = "DOWN", left = "RIGHT", down = "UP", right = "LEFT"})[spot.face]]]
    check(stomped, "she did not stomp facing the player")
    local pages, text = {}, message()
    local from = 1
    for i = 1, #text - 1, 2 do
        if text:sub(i, i + 1) == "fb" then
            pages[#pages + 1] = text:sub(from, i - 1)
            from = i + 2
        end
    end
    pages[#pages + 1] = text:sub(from)
    same(#pages, 4, "pages of the tantrum")
    for i = 1, 3 do same(pages[i], E.waah, "page " .. i) end
    same(pages[4], E.monster, "last page")
    for i = 1, 4 do
        wait(200)
        if picture then shot(picture .. "-cry-" .. i) end
        same(girl().x .. "," .. girl().y, "2,4", "where she is during page " .. i)
        press(A, i < 4 and 40 or 0)
    end
    local halfway, atDoor = false, false
    for _ = 1, 900 do
        local her = girl()
        if not her then break end
        if picture and not halfway and her.x >= 4 then
            halfway = true
            shot(picture .. "-running")
        end
        if picture and not atDoor and her.x .. "," .. her.y == DOOR then
            atDoor = true
            shot(picture .. "-door")
        end
        coroutine.yield()
    end
    watchNpc = false
    waitFor("the note", 900, function() return lineShown(note) end)
    wait(300)
    if opts.noRoom then check(message():find(E.noroom1, 1, true), "the wait is not named") end
    finishTalk(nil, picture and picture .. "-note")
    settle()
    for _, o in ipairs(objects()) do check(o.id ~= CAMERA, "the camera was not handed back") end
    girlAway("after running out")
    same(npcPath[1], "2,4", "where she started from")
    same(npcPath[#npcPath], opts.stays and "2,4" or DOOR, "where she left")
    if opts.stays then same(#npcPath, 1, "tiles she was on") end
    for i = 2, #npcPath do
        local ax, ay = npcPath[i - 1]:match("(%d+),(%d+)")
        local bx, by = npcPath[i]:match("(%d+),(%d+)")
        same(math.abs(ax - bx) + math.abs(ay - by), 1, "tiles from " .. npcPath[i - 1] .. " to " .. npcPath[i])
    end
    same(overlaps, 0, "frames on top of the player or someone else")
    log("path_from_" .. spot.face, table.concat(npcPath, " "))
    same(lines(), GONE .. " " .. note, "lines of the tantrum")
    same(at(), beside, "the player's place")
    same(#scenes, 0, "evolution scenes")
    same(partyBytes(), party, "party")
    same(keptBytes(), kept, "the kept Pokémon")
    same(pending(), true, "still pending")
    same(tradeFlags(), opts.flags or (HAS_OT_ID + STORMED_OFF), "trade flags")
    same(cooldown(), fullWait(level), "wait")
    same(tier(), level, "tier")
    same(noteCount(), opts.noRoom and 0 or 1, "notes held")
    same(flag("FLAG_TEMP_1"), 1, "her hide flag")
    if picture then shot(picture .. "-gone") end
    -- The player is free again.
    check(step(spot.free), "the player cannot walk")
    same(cooldown(), fullWait(level) - 1, "wait after a step")
end

-- She is back and waits for the word. Say sorry and give answers to what she
-- asks next.
local function apologize(answers, expected, what, picture)
    local party, kept, partner = partyBytes(), keptBytes(), partnerBytes()
    local left, flags, level = cooldown(), tradeFlags(), tier()
    scenes, partyAsks = {}, 0
    begin()
    pressUntil("the apology question", function() return yesNoOpen end)
    wait(60)
    if picture then shot(picture .. "-say-sorry") end
    yesNoOpen = false
    press(A, 60)
    pressUntil("her answer", function() return lineShown("Forgiven") end)
    wait(200)
    if picture then shot(picture .. "-forgiven") end
    finishTalk(answers)
    same(lines(), "SaySorry Forgiven " .. expected, "lines " .. what)
    same(tradeFlags(), flags + APOLOGIZED, "trade flags " .. what)
    same(noteCount(), 0, "notes " .. what)
    same(cooldown(), left, "wait " .. what)
    same(tier(), level, "tier " .. what)
    same(pending(), true, "still pending " .. what)
    same(#scenes, 0, "evolution scenes " .. what)
    same(partyBytes(), party, "party " .. what)
    same(keptBytes(), kept, "the kept Pokémon " .. what)
    same(partnerBytes(), partner, "her partner " .. what)
end

-- Out of the front door and back in. From the girl's left the way goes above
-- the stairs, which the collision grid does not show.
local function revisit()
    if pos() < 3 then walkTo(3, 4) end
    walkTo(7, 8)
    leaveBy("down", M.TOWN)
    leaveBy("up", M.LAV)
end

-- Fixture: cut the wait to its last step, take it and come back.
local function passTime()
    emu:write16(tradeBack() + COOLDOWN, 1)
    walkTo(3, 4)
    same(cooldown(), 0, "wait after the last step")
    girlAway("in the same visit")
    revisit()
    check(girl() ~= nil, "she did not come back")
end

-- Offer the party member in a slot as a replacement.
local function offer(slot, answer, expected, what, picture)
    local party, trade = partyBytes(), tradeData()
    scenes, partyAsks = {}, 0
    begin()
    answerYesNo(true)
    pressUntil("the request", function() return lineShown("ShowMeReplacement") end)
    wait(200)
    press(A, 10)
    waitFor("the party menu", 900, function() return isCb2("CB2_UpdatePartyMenu") end)
    wait(120)
    if slot then
        choose(slot)
    else
        press(B, 10)
        waitFor("the field", 900, function() return isCb2("CB2_Overworld") end)
        wait(90)
        same(emu:read8(S.gPartyMenu + 9), PARTY_MENU_CANCEL, "party menu result")
    end
    waitFor(expected, 900, function() return lineShown(expected) end)
    wait(200)
    if picture then shot(picture) end
    finishTalk(answer)
    local prefix = ASK .. expected
    if answer == false then prefix = prefix .. " NoReplacement" end
    same(lines(), prefix, "lines " .. what)
    same(#scenes, 0, "evolution scenes " .. what)
    same(partyBytes(), party, "party " .. what)
    same(tradeData(), trade, "kept record " .. what)
end

-- Offer the replacement in a slot and agree to it. original is the kept record,
-- reason the line that follows for one that does not evolve.
local function giveReplacement(slot, original, id, picture, reason)
    local given = boxOf(slot)
    scenes, partyAsks = {}, 0
    begin()
    answerYesNo(true, picture and picture .. "-asks")
    pressUntil("the request", function() return lineShown("ShowMeReplacement") end)
    wait(200)
    press(A, 10)
    waitFor("the party menu", 900, function() return isCb2("CB2_UpdatePartyMenu") end)
    wait(120)
    choose(slot)
    answerYesNo(true)
    local _, after = handback(slot, original, id, given, reason, picture, false)
    same(lines(), ASK .. "ConfirmReplacement AcceptReplacement GotItBack " .. (reason or "ChangedByTheTrade"),
        "lines for the replacement")
    return after
end

-- Steps back and forth along the empty row by the door, holding the direction,
-- until only a few steps are left above the target; then one at a time.
local function walkUntil(target)
    local x, y = pos()
    if y ~= 7 or x < 6 or x > 10 then walkTo(6, 7) end
    local start, taken = cooldown(), 0
    check(start > target, "already past the target")
    local direction = "right"
    local px, py = pos()
    while cooldown() > target + 8 do
        if px >= 10 then direction = "left" elseif px <= 6 then direction = "right" end
        emu:setKeys(BY[direction].key)
        coroutine.yield()
        local nx, ny = pos()
        if nx ~= px then taken = taken + 1 end
        px, py = nx, ny
    end
    emu:setKeys(0)
    wait(40)
    local nx = pos()
    if nx ~= px then taken = taken + 1 end
    same(cooldown(), start - taken, "wait after walking " .. taken .. " steps")
    while cooldown() > target do
        px = pos()
        if px >= 10 then direction = "left" elseif px <= 6 then direction = "right" end
        local before = cooldown()
        check(step(direction), "blocked on the way")
        same(cooldown(), before - 1, "wait after one step")
    end
end

local function noClock()
    check(emu:read16(emu:read32(S.gSaveBlock2Ptr) + 0x98) ~= 0x4B43, "the game clock is set")
end

-- Her partner is released through the PC: she cries, runs out and stays away,
-- however often the player comes back.
function PHASES.release()
    start(true)
    give("SPECIES_KADABRA", 40)
    give("SPECIES_MEWTWO", 100)
    mark(0)
    arrive()
    goToNpc()
    local original, id, hers = firstTrade("on the first trade", nil)
    release(0, "released")
    same(copiesOf(hers), 0, "copies of hers after releasing")
    same(speciesAt(mon(0)), C.SPECIES_MEWTWO, "lead")
    goToNpc()
    tantrum(SPOTS[1], "released")
    local left = cooldown()
    readNote(1, "note-1")
    same(cooldown(), left, "wait after reading the note")
    talkToNobody("after she left")
    for i = 1, 2 do
        revisit()
        girlAway("on visit " .. i)
        same(flag("FLAG_TEMP_1"), 1, "her hide flag on visit " .. i)
        talkToNobody("on visit " .. i)
        check(cooldown() < left, "the steps of visit " .. i .. " did not count")
        check(cooldown() > C.EB_TRADE_COOLDOWN_STEPS - 200, "the wait jumped")
        left = cooldown()
        same(tradeFlags(), HAS_OT_ID + STORMED_OFF, "trade flags on visit " .. i)
        same(tier(), 1, "tier on visit " .. i)
        same(noteCount(), 1, "notes on visit " .. i)
    end
    same(keptBytes(), original, "the kept Pokémon")
    same(copiesOf(id), 1, "copies of the player's Pokémon")
    noClock()
    save()
    log("original", original)
    log("id", id)
    log("hers", hers)
    log("cooldown", cooldown())
end

-- The tantrum from each side she can be talked to, after a fixture for a partner
-- traded away: its party slot is taken out.
function PHASES.exits()
    start(true)
    give("SPECIES_KADABRA", 40)
    give("SPECIES_PIDGEY", 12)
    arrive()
    goToNpc()
    local original = firstTrade("on the first trade", nil)
    removeSlot(0)
    for i, spot in ipairs(SPOTS) do
        goTo(spot)
        tantrum(spot, i > 1 and "from-" .. spot.face or "traded-away")
        -- Fixture: as if this trade had not had its tantrum, to see the next side.
        emu:write16(tradeBack() + TRADE_FLAGS, HAS_OT_ID)
        emu:write16(tradeBack() + COOLDOWN, 0)
        call("FlagClear", C.FLAG_EB_NINA_TIER_LOW)
        call("RemoveBagItem", C.ITEM_SHAME_NOTE, 1)
        revisit()
        check(girl() ~= nil, "she did not come back")
    end
    -- Only once for each trade.
    goTo(SPOTS[1])
    tantrum(SPOTS[1], nil)
    passTime()
    goToNpc()
    converseNoChange(false, "SaySorry NotSorry", "after her return")
    apologize({false}, "WantsReplacement NoReplacement", "on saying sorry", "exits")
    converseNoChange(false, "WantsReplacement NoReplacement", "after the apology", "asks-for-meowth")
    check(girl() ~= nil, "she left again")
    same(keptBytes(), original, "the kept Pokémon")
end

local function atStart(level)
    same(keptBytes(), P.original, "the kept Pokémon after Continue")
    same(tradeFlags(), HAS_OT_ID + STORMED_OFF, "trade flags after Continue")
    same(tier(), level or 1, "tier after Continue")
    same(noteCount(), 1, "notes after Continue")
    girlAway("after Continue")
    noClock()
end

-- The wait, with button input only: nothing but steps counts.
function PHASES.wait()
    continueGame()
    atStart()
    same(cooldown(), tonumber(P.cooldown), "wait after Continue")
    local left = cooldown()
    wait(3600)
    same(cooldown(), left, "wait after standing still")
    for _ = 1, 3 do
        press(START, 60)
        for _ = 1, 6 do press(DOWN, 20) end
        press(B, 60)
    end
    press(START, 60)
    for _ = 1, 10 do
        if emu:read8(S.sStartMenuOrder + emu:read8(S.sStartMenuCursorPos)) == STARTMENU_POKEMON then break end
        press(DOWN, 15)
    end
    press(A, 60)
    waitFor("the party menu", 900, function() return isCb2("CB2_UpdatePartyMenu") end)
    wait(300)
    dismiss()
    same(cooldown(), left, "wait after menus")
    walkTo(7, 4)
    left = cooldown()
    face("up")
    talk(true) -- the nurse
    same(cooldown(), left, "wait after the nurse")
    walkTo(14, 4)
    left = cooldown()
    check(not step("right"), "walked through the wall")
    same(cooldown(), left, "wait after walking into a wall")
    girlAway("halfway")
    walkUntil(C.EB_TRADE_COOLDOWN_STEPS // 2)
    save()
    log("original", P.original)
    log("id", P.id)
    log("hers", P.hers)
    log("cooldown", cooldown())
end

-- Steps 2,689 to 5,375.
function PHASES.waitBoundary()
    continueGame()
    atStart()
    same(cooldown(), C.EB_TRADE_COOLDOWN_STEPS // 2, "wait after Continue")
    walkUntil(1)
    girlAway("at step 5375")
    -- Fixture: a warp loads the map again without a step.
    warpTo(M.LAV, 7, 7)
    same(cooldown(), 1, "wait after that visit")
    girlAway("on a visit at step 5375")
    save()
    log("original", P.original)
    log("id", P.id)
    log("hers", P.hers)
end

-- Step 5,376.
function PHASES.waitFinal()
    continueGame()
    atStart()
    same(cooldown(), 1, "wait after Continue")
    check(step("left") or step("right"), "could not step")
    same(cooldown(), 0, "wait after 5376 steps")
    girlAway("during the visit the wait ended in")
    talkToNobody("during that visit")
    walkTo(6, 4)
    girlAway("after walking about")
    revisit()
    check(girl() ~= nil, "she did not come back")
    same(graphicsOfGirl(), C.OBJ_EVENT_GFX_LITTLE_GIRL, "her sprite")
    goToNpc()
    shot("back")
    converseNoChange(false, "SaySorry NotSorry", "on her return", "say-sorry")
    check(girl() ~= nil, "she left again")
    same(tradeFlags(), HAS_OT_ID + STORMED_OFF, "trade flags")
    same(tier(), 1, "tier")
    same(noteCount(), 1, "notes")
    save()
    log("original", P.original)
    log("id", P.id)
    log("hers", P.hers)
end

-- Fixtures for the unsuitable ones.
local function unsuitable()
    give("EB_TRADE_SPECIES", C.EB_TRADE_LEVEL - 1)
    give("EB_TRADE_SPECIES", C.EB_TRADE_LEVEL + 1)
    call("ScriptGiveEgg", C.EB_TRADE_SPECIES)
    give("EB_TRADE_SPECIES", C.EB_TRADE_LEVEL, "ITEM_METAL_COAT")
end

-- A wild Route 8 Meowth of the right level, met and caught with button input.
local function catchReplacement()
    call("AddBagItem", C.ITEM_MASTER_BALL, 1)
    warpTo(M.ROUTE8, O.grass[1], O.grass[2])
    local ran = 0
    for _ = 1, 60 do
        for i = 1, 200 do
            if not isCb2("CB2_Overworld") or inBattle() then break end
            step(i % 2 == 1 and "right" or "left")
        end
        waitFor("a wild battle", 2000, function() return isCb2("BattleMainCB2") end)
        wait(60)
        local species, level = speciesAt(S.gEnemyParty), emu:read8(S.gEnemyParty + 84)
        local wanted = species == C.EB_TRADE_SPECIES and level == C.EB_TRADE_LEVEL
        local threw = false
        for _ = 1, 600 do
            if isCb2("CB2_Overworld") and not inBattle() then break end
            if wanted and not threw then
                press(B); press(UP); press(LEFT); press(RIGHT); press(A, 150)
                if inBattle() and not isCb2("BattleMainCB2") then -- the Bag is open
                    press(RIGHT, 40); press(RIGHT, 40); press(A, 40); press(A, 120)
                    shot("wild-meowth")
                    threw = true
                end
            elseif wanted then
                press(B, 20) -- also declines the nickname prompt
            else
                press(B); press(DOWN); press(RIGHT)
                if emu:read8(S.gActionSelectionCursor) == 3 then press(A, 30) end
            end
        end
        dismiss()
        if wanted then
            log("ran_from", ran)
            return
        end
        ran = ran + 1
    end
    check(false, "no Meowth at the right level appeared")
end

-- After the wait: wrong replacements are refused, then a caught Meowth with a
-- nickname and the player's own OT ID becomes her partner.
function PHASES.replacement()
    continueGame()
    same(keptBytes(), P.original, "the kept Pokémon after Continue")
    same(tradeFlags(), HAS_OT_ID + STORMED_OFF + APOLOGIZED, "trade flags after Continue")
    same(tier(), 1, "tier after Continue")
    same(noteCount(), 0, "notes after Continue")
    check(girl() ~= nil, "she is not there")
    unsuitable()
    goToNpc()
    offer(nil, nil, "NoReplacement", "when the menu is cancelled")
    offer(0, nil, "ReplacementWrongSpecies", "for the wrong species", "wrong-species")
    offer(1, nil, "ReplacementWrongLevel", "a level too low", "wrong-level")
    offer(2, nil, "ReplacementWrongLevel", "a level too high")
    offer(3, nil, "ReplacementEgg", "for an Egg", "egg-offered")
    offer(4, nil, "ReplacementHolding", "for one holding an item", "item-offered")
    same(count("ITEM_METAL_COAT"), 0, "Metal Coats in the Bag")
    same(copiesOf(P.id), 1, "copies of the player's Pokémon")
    for _ = 1, 4 do removeSlot(1) end
    catchReplacement()
    same(partyCount(), 2, "party size after the catch")
    same(speciesAt(mon(1)), C.EB_TRADE_SPECIES, "caught species")
    same(record(mon(1)).level, C.EB_TRADE_LEVEL, "caught level")
    setNickname(1, PEPPER)
    local replacement, partner = identity(mon(1)), boxOf(1)
    check(replacement ~= P.hers, "the caught Meowth is hers")
    check(record(mon(1)).otId ~= C.EB_TRADE_OT_ID, "the caught Meowth has her OT ID")
    arrive()
    goToNpc()
    offer(1, false, "ConfirmReplacement", "when the replacement is not confirmed", "confirm-replacement")
    local after = giveReplacement(1, P.original, P.id, "replacement")
    same(after.species, C.SPECIES_ALAKAZAM, "evolved species")
    same(partnerBytes(), partner, "her new partner")
    same(copiesOf(replacement), 1, "copies of the replacement, which she keeps")
    save()
    log("evolved", bytes(mon(1), MON))
    log("partner", partner)
    log("hers", replacement)
    log("id", P.id)
end

-- She offers that very Pokémon afterwards, and a new pending trade can have a
-- tantrum of its own.
function PHASES.replacementReload()
    continueGame()
    same(bytes(mon(1), MON), P.evolved, "the evolved Pokémon after Continue")
    nothingPending("after Continue")
    same(partnerBytes(), P.partner, "her new partner after Continue")
    same(copiesOf(P.id), 1, "copies of the player's Pokémon")
    same(partyCount(), 2, "party size")
    goToNpc()
    converseNoChange(false, "TradeOffer TradeOfferDeclined", "offering again")
    local original, id, hers = firstTrade("with the replacement on offer", "new-partner", P.partner)
    same(hers, P.hers, "the replacement's identity")
    same(name(record(mon(0)).nickname), name(string.format("%02x%02x%02x%02x%02x%02x", table.unpack(PEPPER)) .. "ff"),
        "its nickname")
    tradeHerBack(0, original, id, hers, "ThankYou", nil, false) -- Mewtwo leads
    original, id, hers = firstTrade("on another trade", nil, partnerBytes())
    removeSlot(0)
    goTo(SPOTS[1])
    tantrum(SPOTS[1], "second", {level = 2})
    talkToNobody("after she left again")
    revisit()
    girlAway("on a visit")
    same(tier(), 2, "tier after a visit")
    save()
    log("original", original)
    log("id", id)
    log("hers", hers)
    log("cooldown", cooldown())
end

-- She is back after the first wait. The note is still held until the player says
-- sorry, and saying it clears nothing else.
function PHASES.apology()
    continueGame()
    same(keptBytes(), P.original, "the kept Pokémon after Continue")
    same(tradeFlags(), HAS_OT_ID + STORMED_OFF, "trade flags after Continue")
    same(cooldown(), 0, "wait")
    same(tier(), 1, "tier")
    same(noteCount(), 1, "notes")
    check(girl() ~= nil, "she is not there")
    readNote(1, "note-on-return")
    goToNpc()
    converseNoChange(false, "SaySorry NotSorry", "when not sorry")
    converseNoChange(false, "SaySorry NotSorry", "asked again")
    apologize({false}, "WantsReplacement NoReplacement", "on saying sorry", "apology")
    converseNoChange(false, "WantsReplacement NoReplacement", "after the apology")
    revisit()
    goToNpc()
    converseNoChange(false, "WantsReplacement NoReplacement", "after another visit")
    save()
    log("original", P.original)
    log("id", P.id)
    log("hers", P.hers)
end

-- A later wait, from the save the incident made: the note, repeated visits, a
-- save on the way and one step early.
function PHASES.tierWait()
    local level = math.min(O.tier, 3)
    continueGame()
    atStart(level)
    local left = cooldown()
    same(left, tonumber(P.cooldown), "wait after Continue")
    check(left <= fullWait(level) and left > fullWait(level) - 200, "not the wait for this tier")
    readNote(level, "note-" .. O.tier)
    same(cooldown(), left, "wait after reading the note")
    talkToNobody("during the wait")
    for i = 1, 2 do
        revisit()
        girlAway("on visit " .. i)
        talkToNobody("on visit " .. i)
        check(cooldown() < left and cooldown() > left - 200, "the wait jumped")
        left = cooldown()
        same(tradeFlags(), HAS_OT_ID + STORMED_OFF, "trade flags on visit " .. i)
        same(tier(), level, "tier on visit " .. i)
        same(noteCount(), 1, "notes on visit " .. i)
    end
    walkTo(7, 7)
    save()
    log("middle", cooldown())
    -- Fixture: cut the wait to two steps. The steps, the door and the save are real.
    emu:write16(tradeBack() + COOLDOWN, 2)
    check(step("down"), "could not step")
    same(cooldown(), 1, "wait one step early")
    leaveBy("down", M.TOWN)
    leaveBy("up", M.LAV)
    same(cooldown(), 1, "wait after a visit one step early")
    girlAway("on a visit one step early")
    save()
    log("original", P.original)
    log("id", P.id)
    log("hers", P.hers)
end

-- The last step, her return and the apology, a replacement, and then the next
-- incident.
function PHASES.tierReturn()
    local level = math.min(O.tier, 3)
    continueGame()
    atStart(level)
    same(cooldown(), 1, "wait after Continue")
    check(step("up") or step("left") or step("right"), "could not step")
    same(cooldown(), 0, "wait after the last step")
    girlAway("in the visit the wait ended in")
    revisit()
    check(girl() ~= nil, "she did not come back")
    goToNpc()
    converseNoChange(false, "SaySorry NotSorry", "on return " .. O.tier)
    local slot = partyCount()
    -- Emulation is deterministic, so without a different wait this job could draw
    -- the very Meowth an earlier one gave her, and she would know it as hers.
    wait(61 * O.tier)
    give("EB_TRADE_SPECIES", C.EB_TRADE_LEVEL) -- fixture: a replacement
    local partner = boxOf(slot)
    check(identity(mon(slot)) ~= P.hers, "the fixture repeated her partner")
    apologize({false}, "WantsReplacement NoReplacement", "on saying sorry")
    writeBytes(SCRATCH, P.original)
    local species = speciesAt(SCRATCH)
    local reason = species ~= C.SPECIES_KADABRA and "ThankYou" or nil
    giveReplacement(slot, P.original, P.id, nil, reason)
    same(partnerBytes(), partner, "her new partner")
    same(tier(), level, "tier after the trade")
    same(noteCount(), 0, "notes after the trade")
    goToNpc()
    if O.tier == 4 then
        converseNoChange(false, "TradeOffer TradeOfferDeclined", "after the fourth incident")
        save()
        return
    end
    local original, id, hers = firstTrade("for the next incident", nil, partner)
    removeSlot(0) -- fixture: traded away
    goTo(SPOTS[1])
    tantrum(SPOTS[1], "incident-" .. (O.tier + 1), {level = math.min(O.tier + 1, 3)})
    save()
    log("original", original)
    log("id", id)
    log("hers", hers)
    log("cooldown", cooldown())
end

-- The original partner turns up again after the tantrum, changed.
function PHASES.recovered()
    start(true)
    give("SPECIES_KADABRA", 40)
    give("SPECIES_PIDGEY", 12)
    arrive()
    goToNpc()
    local original, id, hers = firstTrade("on the first trade", nil)
    local away = boxOf(0)
    removeSlot(0) -- fixture: traded away
    goTo(SPOTS[1])
    tantrum(SPOTS[1], nil)
    passTime()
    goToNpc()
    apologize({false}, "WantsReplacement NoReplacement", "while it is still gone")

    -- Fixture: it is back, in the PC.
    writeBytes(emu:read32(S.gPokemonStoragePtr) + 4, away)
    converseNoChange(nil, "PartnerIsInPC", "with it in the PC")
    withdrawFirst()
    local slot = partyCount() - 1
    same(identity(mon(slot)), hers, "her partner after withdrawing")
    put(slot, "MON_DATA_EXP", 27000)
    setNickname(slot, PEPPER)
    put(slot, "MON_DATA_SPECIES", C.SPECIES_PERSIAN)
    call("CalculateMonStats", mon(slot))
    goToNpc()
    converseNoChange(false, "YouFoundThem TradeBackDeclined", "when not giving it back", "found")
    local changed = boxOf(slot)
    local _, after = tradeHerBack(slot, original, id, hers, nil, "recovered", false, "YouFoundThem")
    same(after.species, C.SPECIES_ALAKAZAM, "evolved species")
    same(partnerBytes(), changed, "her partner as it came back")
    save()
    log("partner", partnerBytes())
end

-- The newest save slot is damaged, so the older one, with the trade still
-- pending, is loaded. It must be whole.
local function continueDamaged()
    wait(700)
    for _ = 1, 1500 do
        if hasContinued() then break end
        press(A, 40)
    end
    check(hasContinued(), "Continue never ran")
    for _ = 1, 12 do press(B, 60) end
    toOverworld()
    dismiss()
end

function PHASES.olderSlot()
    continueDamaged()
    same(pending(), true, "pending in the older slot")
    same(partnerBytes(), NO_PARTNER, "a partner left with her")
    same(keptBytes(), P.original, "the kept Pokémon")
    same(bytes(mon(0), MON), P.herRecord, "her Pokémon")
    same(copiesOf(P.id), 1, "copies of the player's Pokémon")
    same(copiesOf(P.hers), 1, "copies of hers")
    goToNpc()
    local _, after = tradeHerBack(0, P.original, P.id, P.hers, nil, nil, false)
    same(after.species, C.SPECIES_ALAKAZAM, "evolved species")
end

-- The newest slot of a second wait is damaged: the save from its middle loads.
function PHASES.tierOlderSlot()
    continueDamaged()
    atStart(2)
    same(cooldown(), tonumber(P.middle), "wait in the older slot")
    readNote(2, "older-slot-note")
    walkTo(3, 4)
    check(cooldown() < tonumber(P.middle), "the steps did not count")
end

-- A full Key Items pocket: her words take the note's place and nothing is lost.
function PHASES.pocket()
    start(true)
    give("SPECIES_KADABRA", 40)
    give("SPECIES_PIDGEY", 12)
    arrive()
    goToNpc()
    local original, id = firstTrade("on the first trade", nil)
    for _, item in ipairs(O.keyItems) do call("AddBagItem", item, 1) end
    for i = 0, KEY_SLOTS - 1 do check(emu:read16(sb1() + KEY_ITEMS + 4 * i) ~= 0, "a free Key Items slot") end
    local pocket = keySlots()
    removeSlot(0) -- fixture: traded away
    goTo(SPOTS[1])
    tantrum(SPOTS[1], "full-pocket", {noRoom = true})
    same(keySlots(), pocket, "the full pocket")
    passTime()
    goToNpc()
    converseNoChange(false, "SaySorry NotSorry", "on her return")
    local slot = partyCount()
    give("EB_TRADE_SPECIES", C.EB_TRADE_LEVEL)
    apologize({false}, "WantsReplacement NoReplacement", "without a note")
    same(keySlots(), pocket, "the full pocket after the apology")
    local after = giveReplacement(slot, original, id, nil)
    same(after.species, C.SPECIES_ALAKAZAM, "evolved species")
    save()
end

---------------------------------------------------------------------------
-- Saves from the build before this one: the same girl, no tiers and no note.
---------------------------------------------------------------------------
local function earlier() return O.earlier[CFG.opts.name] end

local function migrated(old, left)
    same(keptBytes(), old.original, "the kept Pokémon from the earlier build")
    same(tradeFlags(), HAS_OT_ID + STORMED_OFF, "trade flags")
    same(cooldown(), tonumber(left), "the wait as the earlier build left it")
    same(tier(), 1, "tier")
    same(noteCount(), 1, "notes")
    same(copiesOf(old.id), 1, "copies of the player's Pokémon")
end

function PHASES.upgradeWaiting()
    continueGame()
    local old = earlier()
    migrated(old, old.cooldown)
    girlAway("on Continue")
    readNote(1, "upgraded-note")
    same(cooldown(), tonumber(old.cooldown), "wait after reading the note")
    revisit()
    girlAway("on a visit")
    check(cooldown() < tonumber(old.cooldown) and cooldown() > tonumber(old.cooldown) - 200, "the wait jumped")
    same(tier(), 1, "tier after a visit")
    same(noteCount(), 1, "notes after a visit")
    save()
    log("original", old.original)
    log("id", old.id)
    log("cooldown", cooldown())
end

-- The migrated save is not counted or given a note again, and the trade finishes.
function PHASES.upgradeWaitingReload()
    continueGame()
    migrated(P, P.cooldown)
    passTime()
    goToNpc()
    converseNoChange(false, "SaySorry NotSorry", "on her return")
    local slot = partyCount()
    give("EB_TRADE_SPECIES", C.EB_TRADE_LEVEL)
    apologize({false}, "WantsReplacement NoReplacement", "on saying sorry")
    local after = giveReplacement(slot, P.original, P.id, nil)
    same(after.species, C.SPECIES_ALAKAZAM, "evolved species")
    save()
end

function PHASES.upgradeOlderSlot()
    continueDamaged()
    local old = earlier()
    migrated(old, old.olderCooldown)
    girlAway("on Continue")
    readNote(1, "older-slot-note")
end

function PHASES.upgradeReturned()
    continueGame()
    local old = earlier()
    migrated(old, 0)
    check(girl() ~= nil, "she is not there")
    same(graphicsOfGirl(), C.OBJ_EVENT_GFX_LITTLE_GIRL, "her sprite")
    goToNpc()
    converseNoChange(false, "SaySorry NotSorry", "when not sorry")
    local slot = partyCount()
    give("EB_TRADE_SPECIES", C.EB_TRADE_LEVEL)
    apologize({false}, "WantsReplacement NoReplacement", "on saying sorry")
    local after = giveReplacement(slot, old.original, old.id, nil)
    same(after.species, C.SPECIES_ALAKAZAM, "evolved species")
    save()
end

local function slotOf(id)
    for i = 0, partyCount() - 1 do
        if identity(mon(i)) == id then return i end
    end
end

local function otName(address) return name(record(address).otName) end

-- A completed trade: she still holds the partner she got back, whatever its OT.
function PHASES.upgradeKept()
    continueGame()
    local old = earlier()
    nothingPending("in the earlier save")
    same(partnerBytes(), old.partner, "her retained partner")
    local slot = slotOf(old.id)
    check(slot ~= nil, "the player's Pokémon is gone")
    same(bytes(mon(slot), MON), old.evolved, "the player's Pokémon")
    same(tier(), 0, "tier")
    same(noteCount(), 0, "notes")
    goToNpc()
    converseNoChange(false, "TradeOffer TradeOfferDeclined", "offering again")
    local original, id, hers = firstTrade("with her retained partner", "retained", old.partner)
    same(hers, old.hers, "the partner's identity")
    if O.trader == "maude" then
        same(otName(mon(0)), E.maude, "the OT she was made with")
    else
        check(otName(mon(0)) ~= E.maude and otName(mon(0)) ~= E.nina, "the replacement's own OT was lost")
        same(nickname(mon(0)), name(string.format("%02x%02x%02x%02x%02x%02x", table.unpack(PEPPER)) .. "ff"), "its nickname")
    end
    save()
    log("original", original)
    log("id", id)
    log("hers", hers)
    log("partner", old.partner)
    log("herRecord", bytes(mon(0), MON))
end

function PHASES.upgradeKeptReload()
    continueGame()
    same(keptBytes(), P.original, "the kept Pokémon after Continue")
    same(bytes(mon(0), MON), P.herRecord, "her partner after Continue")
    goToNpc()
    tradeHerBack(0, P.original, P.id, P.hers, "ThankYou", "retained-back", false)
    same(partnerBytes(), P.partner, "her partner, record for record")
    save()
end

---------------------------------------------------------------------------
-- The exit when memory is short
---------------------------------------------------------------------------
local function heapBlocks()
    local list, address = {}, S.gHeap
    repeat
        list[#list + 1] = {used = emu:read16(address) ~= 0, size = emu:read32(address + 4)}
        address = emu:read32(address + 12)
    until address == S.gHeap or #list > 500
    return list
end

local function largestFree()
    local size = 0
    for _, block in ipairs(heapBlocks()) do
        if not block.used and block.size > size then size = block.size end
    end
    return size
end

-- Fill the heap with the game's own Alloc until the largest free block is exactly
-- wanted bytes. Returns what to Free afterwards.
local function squeeze(wanted)
    local held, biggest, at_ = {}, 0, nil
    while largestFree() > 0 do
        local size = largestFree()
        held[#held + 1] = call("Alloc", size)
        check(held[#held] ~= 0, "the ballast could not be allocated")
        if size > biggest then biggest, at_ = size, #held end
    end
    call("Free", held[at_])
    held[at_] = call("Alloc", biggest - wanted - 16) -- 16: a block header
    same(largestFree(), wanted, "largest free block")
    return held
end

-- Set the collision bits of the door mats, or put them back.
local function wallDoor(saved)
    local width, data = emu:read32(S.VMap), emu:read32(S.VMap + 8)
    local old = {}
    for i, x in ipairs({6, 7, 8}) do
        local address = data + 2 * ((x + MAP_OFFSET) + (8 + MAP_OFFSET) * width)
        old[i] = emu:read16(address)
        emu:write16(address, saved and saved[i] or (old[i] | 0x0C00))
    end
    return old
end

-- Her partner is gone and the search for the door gets no room, or no route.
function PHASES.lowMemory()
    start(true)
    give("SPECIES_KADABRA", 40)
    give("SPECIES_MEWTWO", 100)
    mark(0)
    arrive()
    goToNpc()
    local original, id, hers = firstTrade("on the first trade", nil)
    removeSlot(0) -- fixture: traded away
    -- One case from above her, where the camera pans to the door first.
    local spot = O.leave == "second" and SPOTS[3] or SPOTS[1]
    goTo(spot)
    local held, walls = {}, nil
    if O.leave == "noRoute" then
        walls = wallDoor()
    else
        local wanted = ({first = 132, second = 200, short = O.workspace - 4, exact = O.workspace})[O.leave]
        held = squeeze(wanted)
        log("largest_free", largestFree())
    end
    log("workspace", O.workspace)

    if O.expectAssert then
        begin()
        pressUntil("the allocator assert", function() return #asserts > 0 end)
        wait(900)
        shot("assert")
        log("after_assert", "note shown " .. tostring(lineShown("GotShameNote")) .. ", field free " .. tostring(idle())
            .. ", trade flags " .. tradeFlags() .. ", wait " .. cooldown())
        check(asserts[1].file:find("malloc", 1, true), "the assert is not the allocator's")
        return
    end

    tantrum(spot, "low-memory", {stays = O.leave ~= "exact"})
    if walls then wallDoor(walls) end
    for _, address in ipairs(held) do call("Free", address) end
    check(largestFree() > 0x4000, "the heap was not given back")
    same(partyCount(), 1, "party size")
    same(copiesOf(id), 1, "copies of the player's Pokémon")
    revisit()
    girlAway("on a visit")
    same(tier(), 1, "tier")
    same(noteCount(), 1, "notes")
    save()
    log("original", original)
    log("id", id)
    log("cooldown", cooldown())
end

function PHASES.lowMemoryReload()
    continueGame()
    atStart(1)
    same(cooldown(), tonumber(P.cooldown), "wait after Continue")
    same(copiesOf(P.id), 1, "copies of the player's Pokémon")
    passTime()
    goToNpc()
    converseNoChange(false, "SaySorry NotSorry", "on her return")
end

-- Stock FireRed continues and saves the trade halfway through her wait.
function PHASES.stockSave()
    continueGame()
    same(keptBytes(), P.original, "the kept Pokémon in stock FireRed")
    local left = cooldown()
    same(left, C.EB_TRADE_COOLDOWN_STEPS // 2, "wait in stock FireRed")
    check(step("left") or step("right") or step("up"), "could not step")
    same(cooldown(), left, "wait after a step in stock FireRed")
    save()
    save()
    log("original", P.original)
    log("cooldown", left)
    log("trade", tradeBytes())
end

function PHASES.afterStock()
    continueGame()
    same(tradeBytes(), P.trade, "the record after a stock save")
    girlAway("after a stock save")
    passTime()
    goToNpc()
    converseNoChange(false, "SaySorry NotSorry", "after a stock save")
    apologize({false}, "WantsReplacement NoReplacement", "after a stock save")
end

-- Saves made by the previous implementation with a trade pending: the old woman
-- is on the map, and the record ends after the player's Pokémon.
local function previous()
    continueGame()
    same(keptBytes(), O.previous[CFG.opts.name].original, "the kept Pokémon from the previous build")
    same(bytes(tradeBack() + OT_ID, TRADE_SIZE - OT_ID), string.rep("00", TRADE_SIZE - OT_ID), "later fields")
    same(tradeFlags(), 0, "trade flags")
    same(tier(), 0, "tier")
    same(noteCount(), 0, "notes")
    same(graphicsOfGirl(), C.OBJ_EVENT_GFX_LITTLE_GIRL, "sprite on Continue")
    shot("continued")
    return O.previous[CFG.opts.name]
end

function PHASES.previousHere()
    local old = previous()
    goToNpc()
    converseNoChange(false, "ChangedMind TradeBackDeclined", "declining")
    local _, after = tradeHerBack(0, old.original, old.id, old.hers, nil, "previous", false)
    same(after.species, C.SPECIES_ALAKAZAM, "evolved species")
    same(name(record(tradeBack() + PARTNER).nickname), E.biscuit, "her partner")
end

function PHASES.previousInPc()
    local old = previous()
    goToNpc()
    converseNoChange(nil, "PartnerIsInPC", "with hers in the PC")
    withdrawFirst()
    goToNpc()
    local _, after = tradeHerBack(partyCount() - 1, old.original, old.id, old.hers, nil, nil, false)
    same(after.species, C.SPECIES_ALAKAZAM, "evolved species")
end

function PHASES.previousReleased()
    local old = previous()
    for _ = 1, 4 do removeSlot(1) end
    goTo(SPOTS[1])
    tantrum(SPOTS[1], "previous", {flags = STORMED_OFF})
    passTime()
    give("EB_TRADE_SPECIES", C.EB_TRADE_LEVEL)
    local partner = boxOf(1)
    goToNpc()
    apologize({false}, "WantsReplacement NoReplacement", "on saying sorry")
    local after = giveReplacement(1, old.original, old.id, nil)
    same(after.species, C.SPECIES_ALAKAZAM, "evolved species")
    same(partnerBytes(), partner, "her new partner")
end

-- The boundary with a door visit on each side: the wait is started at two steps
-- by a fixture, then crossed with button input.
function PHASES.doorBoundary()
    continueGame()
    atStart()
    walkTo(7, 7)
    emu:write16(tradeBack() + COOLDOWN, 2)
    check(step("down"), "could not step")
    same(cooldown(), 1, "wait one step early")
    leaveBy("down", M.TOWN)
    leaveBy("up", M.LAV)
    same(cooldown(), 1, "wait after a visit one step early")
    girlAway("on a visit one step early")
    same(flag("FLAG_TEMP_1"), 1, "her hide flag")
    check(step("up"), "could not step")
    same(cooldown(), 0, "wait after the last step")
    girlAway("in the visit the wait ended in")
    revisit()
    check(girl() ~= nil, "she did not come back")
    same(flag("FLAG_TEMP_1"), 0, "her hide flag on her return")
    goToNpc()
    converseNoChange(false, "SaySorry NotSorry", "on her return")
    same(tier(), 1, "tier")
    same(noteCount(), 1, "notes")
end

-- A save made inside the Center by a build without the NPC. Stock FireRed has
-- the same object list as earlier EarthBrown builds.
function PHASES.oldSave()
    start(false)
    give("SPECIES_KADABRA", 40)
    arrive()
    walkTo(3, 4)
    save()
end

local function listObjects()
    local list = {}
    for _, o in ipairs(objects()) do list[#list + 1] = o.id .. "@" .. o.x .. "," .. o.y end
    table.sort(list)
    return table.concat(list, " ")
end

function PHASES.oldSaveUpgrade()
    continueGame()
    nothingPending("in an older save")
    log("onContinue", listObjects())
    shot("continued")
    step("down")
    step("up")
    step("left")
    step("right")
    log("afterSteps", listObjects())
    shot("after-steps")
    local ids = {}
    for _, o in ipairs(objects()) do
        ids[o.id] = o.x .. "," .. o.y
    end
    same(ids[0], nil, "a stray object")
    same(ids[NPC], "2,4", "the girl after a step")
    same(graphicsOfGirl(), C.OBJ_EVENT_GFX_LITTLE_GIRL, "her sprite")
    goToNpc()
    converseNoChange(false, "TradeOffer TradeOfferDeclined", "before leaving the map")
    walkTo(7, 8)
    leaveBy("down", M.TOWN)
    leaveBy("up", M.LAV)
    log("reentered", listObjects())
    goToNpc()
    converseNoChange(false, "TradeOffer TradeOfferDeclined", "after re-entering")
end

-- The room still works around the NPC, with a trade pending throughout.
function PHASES.facilities()
    continueGame()
    local trade = tradeBytes()
    same(pending(), true, "a trade is pending")
    -- From the NPC's other side, and from above it.
    for _, spot in ipairs(SPOTS) do
        goTo(spot)
        converseNoChange(false, "ChangedMind TradeBackDeclined", "from " .. spot.face)
    end
    -- Stairs, both ways. The waypoint keeps the path off the stair railing,
    -- which the collision grid alone does not show.
    walkTo(3, 4)
    walkTo(3, 6)
    leaveBy("left", M.LAV2F)
    shot("upstairs")
    wait(60)
    leaveBy("left", M.LAV)
    shot("downstairs")
    wait(60)
    -- Nurse.
    put(0, "MON_DATA_HP", 1)
    walkTo(7, 4)
    face("up")
    talk(true)
    same(record(mon(0)).hp, record(mon(0)).maxHp, "HP after the nurse")
    -- PC: boot it, then back out.
    walkTo(11, 2)
    face("up")
    resetTalk()
    press(A, 90)
    check(not idle(), "the PC did not start")
    shot("pc")
    dismiss()
    -- Front door and back.
    walkTo(7, 8)
    leaveBy("down", M.TOWN)
    leaveBy("up", M.LAV)
    goToNpc()
    converseNoChange(false, "ChangedMind TradeBackDeclined", "after re-entering")
    same(tradeBytes(), trade, "kept record after the tour")
end

local main = coroutine.create(function()
    wait(1)
    watch()
    hookService()
    if S.ShowPokemonStorageSystemPC then
        emu:setBreakpoint(function() pcOpened = true end, S.ShowPokemonStorageSystemPC)
    end
    PHASES[CFG.phase]()
    if not O.expectAssert then same(#asserts, 0, "asserts hit") end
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
end

tradeBackTest()
