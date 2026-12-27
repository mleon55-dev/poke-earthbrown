-- Held-Mail consistency test, autorun inside mGBA 0.11. run.py prepends a CFG
-- table (scenario, phase, symbol addresses, stub bytes, log and save paths).
-- State is seeded by calling the game's own functions; the "battle" and "menus"
-- scenarios then act through the ordinary battle and menu screens.

local MAILBOX, STUB = 0x0203FC00, 0x0203FD00 -- unused top of EWRAM
local A, B, START, RIGHT, LEFT, UP, DOWN = 1, 2, 8, 16, 32, 64, 128
local S = CFG.sym

local MEWTWO, RATTATA, SNORLAX, WOBBUFFET = 150, 19, 143, 202
local SPLASH, RECYCLE, KNOCK_OFF = 150, 278, 282
local NONE, NUGGET, ORANGE, HARBOR, CHERI, ORAN = 0, 110, 121, 122, 133, 139
local NO_MAIL = 255
local HELD, MAIL, SPECIES, STATUS = 12, 64, 11, 55
local PARTY_SIZE, MON_SIZE, MAIL_COUNT, MAIL_SIZE = 6, 100, 16, 36
local MAIL_OFFSET, STORAGE_SIZE = 0x2CD0, 0x83D0
local FLAG_SYS_POKEMON_GET = 0x828
local LINK, TRAINER_TOWER = 1 << 1, 1 << 19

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

local function setMainCallback(name)
    emu:write32(S.gMain, 0)
    emu:write32(S.gMain + 4, S[name] + 1)
    emu:write8(S.gMain + 0x438, 0)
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
-- Game state
---------------------------------------------------------------------------
local scratch -- heap block for arguments and fake structures

local function party(slot) return S.gPlayerParty + MON_SIZE * slot end
local function enemy(slot) return S.gEnemyParty + MON_SIZE * slot end
local function sb1() return emu:read32(S.gSaveBlock1Ptr) end
local function record(id) return sb1() + MAIL_OFFSET + MAIL_SIZE * id end

local function get(mon, field) return call("GetMonData3", mon, field, 0) & 0xFFFFFFFF end

local function set(mon, field, value)
    emu:write32(scratch, value)
    call("SetMonData", mon, field, scratch)
end

local function hex(address, length)
    local text = {}
    for i = 0, length - 1 do text[#text + 1] = string.format("%02x", emu:read8(address + i)) end
    return table.concat(text)
end

local function copy(from, to, length)
    for i = 0, length - 1 do emu:write8(to + i, emu:read8(from + i)) end
end

local function hashBytes(address, length)
    local data, h = emu:readRange(address, length), 2166136261
    for i = 1, #data do h = ((h ~ data:byte(i)) * 16777619) & 0xFFFFFFFF end
    return string.format("%08x", h)
end

-- Item IDs of all 16 Mail records: 0-5 belong to the party, 6-15 to the PC.
local function records()
    local ids = {}
    for id = 0, MAIL_COUNT - 1 do ids[#ids + 1] = emu:read16(record(id) + 0x20) end
    return table.concat(ids, ",")
end

local function recordBytes() return hashBytes(record(0), MAIL_SIZE * MAIL_COUNT) end
local function storageHash() return hashBytes(emu:read32(S.gPokemonStoragePtr), STORAGE_SIZE) end

local function held(slot) return get(party(slot), HELD) end
local function mailId(slot) return get(party(slot), MAIL) end
local function mon(slot) return string.format("%d/%d", held(slot), mailId(slot)) end
local function bag(item) return call("CheckBagHasItem", item, 1) & 0xFF end

local function setRecord(id, item, tag)
    for i = 0, MAIL_SIZE - 1 do emu:write8(record(id) + i, 0) end
    emu:write8(record(id) + 0x12, tag or (0xBB + id)) -- tells records apart
    emu:write8(record(id) + 0x13, 0xFF)
    emu:write16(record(id) + 0x20, item)
end

local function clearRecords() call("ClearMailData") end

local function snapshot(prefix)
    for slot = 0, 2 do
        log(prefix .. "_mon" .. slot, mon(slot))
        log(prefix .. "_raw" .. slot, hex(party(slot), MON_SIZE))
    end
    log(prefix .. "_records", records())
    log(prefix .. "_recordhash", recordBytes())
    log(prefix .. "_storage", storageHash())
end

---------------------------------------------------------------------------
-- Boot and save
---------------------------------------------------------------------------
local function toOverworld()
    waitFor("overworld", 3000, function() return isCb2("CB2_Overworld") end)
    wait(180)
end

local function newGame()
    -- With no save file, play through the title screen and opening speech.
    wait(700)
    for i = 1, 1500 do
        if isCb2("CB2_Overworld") then break end
        press(i % 6 == 0 and START or A, 20)
    end
    toOverworld()
    scratch = call("Alloc", 0x200)
    call("FlagSet", FLAG_SYS_POKEMON_GET)
    -- Fill the party, send a seventh Pokemon to the PC, then build the test party.
    call("ZeroPlayerPartyMons")
    for _ = 1, 6 do call("ScriptGiveMon", RATTATA, 5) end
    call("ScriptGiveMon", SNORLAX, 30)
    call("ZeroPlayerPartyMons")
    call("ScriptGiveMon", MEWTWO, 100)
    call("ScriptGiveMon", MEWTWO, 100)
    call("ScriptGiveMon", WOBBUFFET, 50)
    set(party(2), HELD, NUGGET) -- a bystander that must never change
end

local function loadSave()
    -- Go through the title screen and Continue, as a player would. Jumping
    -- straight to the continue callback leaves PC storage unloaded.
    wait(700)
    log("load_status", emu:read16(S.gSaveFileStatus))
    for _ = 1, 200 do
        if isCb2("CB2_Overworld") then break end
        press(A, 40)
    end
    for _ = 1, 12 do press(B, 60) end -- skip the recap of earlier play
    shot("continued")
    toOverworld()
    scratch = call("Alloc", 0x200)
end

local function save()
    log("save_result", call("TrySavingData", 0) & 0xFF)
    wait(120)
end

---------------------------------------------------------------------------
-- Battle: Cheri Berry is eaten in slot 0, the Pokemon switched into that slot
-- has its held item knocked off, then uses Recycle.
---------------------------------------------------------------------------
local function awaitingAction()
    return emu:read32(S.gBattlerControllerFuncs) == S.HandleInputChooseAction + 1
end

local function toActionMenu()
    for _ = 1, 200 do
        if awaitingAction() then wait(10) return end
        press(B, 20)
    end
    shot("no-action-menu")
    error("battle never asked for an action")
end

local function chooseFirstMove()
    press(LEFT) press(UP) press(A)
    waitFor("move menu", 300, function()
        return emu:read32(S.gBattlerControllerFuncs) == S.HandleInputChooseMove + 1
    end)
    press(LEFT) press(UP) press(A, 10)
end

local function switchToSecond()
    press(LEFT) press(UP) press(DOWN) press(A)
    waitFor("party menu", 600, function() return isCb2("CB2_UpdatePartyMenu") end)
    wait(90)
    press(RIGHT, 30)
    if emu:read8(S.gPartyMenu + 9) ~= 1 then error("cursor not on the second Pokemon") end
    press(A, 40) -- actions
    press(A, 10) -- Shift
end

local function battle(item)
    newGame()
    clearRecords()
    set(party(0), HELD, CHERI)
    set(party(0), STATUS, 0x40)
    call("SetMonMoveSlot", party(0), SPLASH, 0)
    call("SetMonMoveSlot", party(1), RECYCLE, 0)
    if item == ORANGE then
        emu:write32(S.gSpecialVar_ItemId, 0)
        call("GiveMailToMon", party(1), ORANGE)
        emu:write16(record(0), 0x1234) -- a recognisable message word
    else
        set(party(1), HELD, item)
    end
    snapshot("start")

    call("CreateScriptedWildMon", RATTATA, 3, 0)
    for i = 0, 3 do call("SetMonMoveSlot", enemy(0), KNOCK_OFF, i) end
    call("StartScriptedWildBattle")
    waitFor("battle", 2000, function() return isCb2("BattleMainCB2") end)

    toActionMenu()
    chooseFirstMove() -- turn 1: Splash; the Cheri Berry cures paralysis
    wait(30)
    toActionMenu()
    log("turn1_used", emu:read16(emu:read32(S.gBattleStruct) + 0xB8))
    switchToSecond() -- turn 2: the incoming Pokemon is hit by Knock Off
    wait(30)
    toActionMenu()
    log("turn2_party", mon(1))
    log("turn2_battle_item", emu:read16(S.gBattleMons + 0x2E))
    log("turn2_knocked", emu:read8(S.gWishFutureKnock + 0x29))
    chooseFirstMove() -- turn 3: Recycle
    for i = 1, 6 do wait(35) shot("recycle-" .. i) press(B, 5) end
    toActionMenu()
    log("turn3_party", mon(1))
    log("turn3_used", emu:read16(emu:read32(S.gBattleStruct) + 0xB8))
    log("turn3_records", records())

    press(LEFT) press(UP) press(DOWN) press(RIGHT) press(A, 30) -- Run
    for _ = 1, 100 do
        if isCb2("CB2_Overworld") then break end
        press(B, 20)
    end
    toOverworld()
    scratch = call("Alloc", 0x200)
    log("outcome", emu:read8(S.gBattleOutcome))
    snapshot("after")
    save()
end

---------------------------------------------------------------------------
-- Ordinary Mail use through the party menu, bag and PC Mailbox
---------------------------------------------------------------------------
local function inParty() return isCb2("CB2_UpdatePartyMenu") end

local function openParty()
    setMainCallback("CB2_PartyMenuFromStartMenu")
    waitFor("party menu", 600, inParty)
    wait(60)
end

local function closeMenus()
    for _ = 1, 40 do
        if isCb2("CB2_Overworld") then break end
        press(B, 30)
    end
    waitFor("overworld", 600, function() return isCb2("CB2_Overworld") end)
    press(B, 30) -- the start menu left open behind a party or bag screen
    press(B, 30)
    wait(60)
end

-- Cursor on the first Pokemon -> its Item (or Mail) submenu.
local function openItemMenu()
    openParty()
    press(A, 40)
    press(UP) press(UP) press(A, 40)
end

local function giveFromPartyMenu()
    openItemMenu()
    press(A, 40) -- Give
    waitFor("bag", 600, function() return isCb2("CB2_BagMenuRun") end)
    wait(60)
    press(A, 40) -- first item in the pocket
    waitFor("leaving bag", 600, function() return not isCb2("CB2_BagMenuRun") end)
    wait(90)
end

local function writeMail()
    waitFor("mail writing screen", 600, function() return isCb2("CB2_EasyChatScreen") end)
    wait(90)
    press(A, 60) -- first word slot
    press(A, 60) -- first group
    press(A, 60) -- first word
    shot("writing")
    press(START, 40) -- jump to OK
    press(A, 60)
    press(A, 90) -- confirm
    for _ = 1, 10 do
        if not isCb2("CB2_EasyChatScreen") then break end
        press(A, 60)
    end
    waitFor("party after writing", 900, inParty)
    wait(90)
end

local function cancelMail()
    waitFor("mail writing screen", 600, function() return isCb2("CB2_EasyChatScreen") end)
    wait(90)
    press(B, 60)
    press(UP) press(A, 90) -- "Yes, quit"
    for _ = 1, 6 do
        if not isCb2("CB2_EasyChatScreen") then break end
        press(A, 60)
    end
    waitFor("party after cancelling", 900, inParty)
    wait(90)
end

local function readMail()
    openItemMenu()
    shot("mail-menu")
    press(A, 30) -- Read
    waitFor("mail view", 600, function() return isCb2("CB2_RunShowMailCB") end)
    wait(120)
    shot("reading")
    log("read_view", 1)
    press(B, 60)
    waitFor("party after reading", 900, inParty)
    wait(60)
end

local function takeToPC()
    openItemMenu()
    press(DOWN) press(A, 60) -- Take
    press(A, 90) -- Yes, send to PC
    shot("sent-to-pc")
end

local function loseMessage()
    openItemMenu()
    press(DOWN) press(A, 150) -- Take
    press(DOWN, 40) press(A, 150) -- No, do not send to PC: the message will be lost
    press(A, 90) -- Yes
    shot("message-lost")
end

local function mailboxGive()
    call("BedroomPC")
    wait(240)
    shot("pc-menu")
    press(DOWN, 40) press(A, 90) -- Mailbox
    shot("mailbox")
    press(A, 180) -- first Mail
    shot("mail-submenu")
    press(DOWN, 40) press(DOWN, 40) press(A, 90) -- Give
    waitFor("party from mailbox", 600, inParty)
    wait(60)
    press(A, 90) -- first Pokemon
    shot("mailbox-given")
    press(B, 90)
    for _ = 1, 12 do press(B, 40) end
end

local function step(name, ...)
    log(name .. "_mon0", mon(0))
    log(name .. "_records", records())
    for _, item in ipairs({ORANGE, NUGGET}) do
        log(name .. (item == ORANGE and "_bagmail" or "_bagnugget"), bag(item))
    end
    log(name .. "_others", hashBytes(party(1), MON_SIZE * 2))
    log(name .. "_storage", storageHash())
    shot(name)
end

local function menus()
    newGame()
    clearRecords()
    call("AddBagItem", ORANGE, 3)
    step("start")

    giveFromPartyMenu() writeMail() shot("gave")
    press(A, 60) closeMenus()
    step("give")
    log("give_message", emu:read16(record(mailId(0) % MAIL_COUNT)))

    readMail() closeMenus()
    step("read")

    takeToPC() press(A, 60) closeMenus()
    step("topc")

    mailboxGive() closeMenus()
    step("mailbox")

    loseMessage() press(A, 60) closeMenus()
    step("lose")

    giveFromPartyMenu() cancelMail() closeMenus()
    step("cancel")

    call("AddBagItem", NUGGET, 1)
    call("RemoveBagItem", ORANGE, 3)
    giveFromPartyMenu() press(A, 60) closeMenus()
    step("giveitem")

    openItemMenu() press(DOWN) press(A, 90) press(A, 60) closeMenus()
    step("takeitem")

    call("RemoveBagItem", NUGGET, 1)
    call("AddBagItem", ORANGE, 1)
    giveFromPartyMenu() writeMail() press(A, 60) closeMenus()
    step("final")
    snapshot("after")
    save()
end

---------------------------------------------------------------------------
-- Invalid state through the real menus
---------------------------------------------------------------------------
local function fillPartyRecords()
    clearRecords()
    for id = 0, PARTY_SIZE - 1 do setRecord(id, HARBOR) end
    setRecord(PARTY_SIZE, ORANGE) -- one PC Mail
end

local function invalid()
    newGame()

    -- A Pokemon holding a Mail item whose index points outside every record.
    clearRecords()
    setRecord(PARTY_SIZE, HARBOR)
    set(party(0), HELD, ORANGE)
    set(party(0), MAIL, 40)
    log("unbacked_start", mon(0))
    log("unbacked_recordhash_before", recordBytes())
    openItemMenu()
    shot("unbacked-menu")
    -- Stock offers Read and Take Mail here, which would use record 40. The
    -- control only records that menu.
    if S.HasFreePartyMailRecord then
        press(DOWN, 40) press(A, 150) press(A, 60) -- Take
    end
    closeMenus()
    log("unbacked_mon0", mon(0))
    log("unbacked_bagmail", bag(ORANGE))
    log("unbacked_recordhash_after", recordBytes())
    if not S.HasFreePartyMailRecord then call("AddBagItem", ORANGE, 1) end

    -- Every party record is occupied but no Pokemon owns one: give from party.
    set(party(0), HELD, NONE)
    set(party(0), MAIL, NO_MAIL)
    fillPartyRecords()
    log("full_recordhash_before", recordBytes())
    local before = hashBytes(sb1(), 0x3D68)
    giveFromPartyMenu()
    wait(150)
    shot("full-give")
    log("full_writing_screen", isCb2("CB2_EasyChatScreen") and 1 or 0)
    log("full_mon0", mon(0))
    log("full_records", records())
    log("full_recordhash_after", recordBytes())
    if isCb2("CB2_EasyChatScreen") then return end -- stock: writing to record 255
    press(A, 60) closeMenus()
    log("full_bagmail", bag(ORANGE))

    -- Same, from the bag.
    setMainCallback("CB2_BagMenuFromStartMenu")
    waitFor("bag", 600, function() return isCb2("CB2_BagMenuRun") end)
    wait(60)
    press(A, 60) press(DOWN) press(A, 90) -- Give
    waitFor("party from bag", 600, inParty)
    wait(60)
    press(A, 240)
    shot("full-bag-give")
    log("fullbag_writing_screen", isCb2("CB2_EasyChatScreen") and 1 or 0)
    press(A, 60) closeMenus()
    log("fullbag_mon0", mon(0))
    log("fullbag_bagmail", bag(ORANGE))
    log("fullbag_recordhash_after", recordBytes())
end

local function fullMailbox()
    newGame()
    fillPartyRecords()
    log("start_records", records())
    mailboxGive() closeMenus()
    log("mon0", mon(0))
    log("records", records())
end

---------------------------------------------------------------------------
-- Direct calls: validation, Recycle, trade and daycare
---------------------------------------------------------------------------
local IDS = {0, 5, 6, 15, 16, 254, NO_MAIL}

local function holdMail(slot, item, id)
    set(party(slot), HELD, item)
    set(party(slot), MAIL, id)
end

local function validation()
    local hasClear = S.ClearUnbackedMailId ~= nil
    for _, id in ipairs(IDS) do
        clearRecords()
        if id < MAIL_COUNT then setRecord(id, ORANGE) end
        holdMail(0, ORANGE, id)
        log("has_" .. id, call("MonHasMail", party(0)) & 0xFF)
    end
    clearRecords()
    setRecord(2, HARBOR)
    holdMail(0, ORANGE, 2)
    log("has_mismatch", call("MonHasMail", party(0)) & 0xFF)
    setRecord(2, ORANGE)
    holdMail(0, NUGGET, 2)
    log("has_nonmail", call("MonHasMail", party(0)) & 0xFF)

    -- Send to PC: a party record, then an index that names a PC record.
    for _, id in ipairs({0, 6}) do
        clearRecords()
        setRecord(id, ORANGE)
        holdMail(0, ORANGE, id)
        log("topc" .. id .. "_return", call("TakeMailFromMon2", party(0)) & 0xFF)
        log("topc" .. id .. "_mon0", mon(0))
        log("topc" .. id .. "_records", records())
    end

    if not hasClear then return end
    for _, id in ipairs({16, 254, NO_MAIL}) do
        clearRecords()
        holdMail(0, ORANGE, id)
        local block = hashBytes(sb1(), 0x3D68)
        log("reject" .. id .. "_return", call("TakeMailFromMon2", party(0)) & 0xFF)
        call("TakeMailFromMon", party(0))
        log("reject" .. id .. "_unchanged", block == hashBytes(sb1(), 0x3D68) and 1 or 0)
        log("reject" .. id .. "_mon0", mon(0))
        call("ClearUnbackedMailId", party(0))
        log("reject" .. id .. "_cleared", mon(0))
    end
    clearRecords()
    setRecord(0, ORANGE)
    holdMail(0, ORANGE, 0)
    call("ClearUnbackedMailId", party(0))
    log("keep_valid", mon(0))
    holdMail(0, NUGGET, 9)
    call("ClearUnbackedMailId", party(0))
    log("keep_nonmail", mon(0))

    clearRecords()
    log("free_empty", call("HasFreePartyMailRecord") & 0xFF)
    for id = 0, PARTY_SIZE - 1 do setRecord(id, ORANGE) end
    log("free_full", call("HasFreePartyMailRecord") & 0xFF)
    setRecord(5, NONE)
    log("free_last", call("HasFreePartyMailRecord") & 0xFF)
end

local function recycleCases()
    local fake, script = call("Alloc", 0x200), call("Alloc", 0x40)
    local realStruct = emu:read32(S.gBattleStruct)
    local function run(name, flags, battler, item)
        for i = 0, 0x1FF do emu:write8(fake + i, 0) end
        holdMail(0, item, item == ORANGE and 0 or NO_MAIL)
        emu:write32(S.gBattleStruct, fake)
        emu:write32(S.gBattleTypeFlags, flags)
        emu:write8(S.gBattlerAttacker, battler)
        emu:write16(S.gBattlerPartyIndexes + 2 * battler, 0)
        emu:write8(S.gBattlerPositions, 0)
        emu:write8(S.gBattlerPositions + 1, 1)
        emu:write16(S.gBattleMons + 0x58 * battler + 0x2E, 0)
        emu:write16(fake + 0xB8 + 2 * battler, CHERI)
        emu:write8(script, 0)
        for i = 0, 3 do -- failure target, stored unaligned
            emu:write8(script + 1 + i, ((script + 0x20) >> (8 * i)) & 0xFF)
        end
        emu:write32(S.gBattlescriptCurrInstr, script)
        call("Cmd_tryrecycleitem")
        local result = emu:read32(S.gBattlescriptCurrInstr)
        log("recycle_" .. name, result == script + 5 and "recycled" or result == script + 0x20 and "failed" or "?")
        emu:write32(S.gBattleTypeFlags, 0)
        emu:write32(S.gBattleControllerExecFlags, 0)
        emu:write32(S.gBattleStruct, realStruct)
    end
    run("wild_mail", 0, 0, ORANGE)
    run("tower_mail", TRAINER_TOWER, 0, ORANGE)
    run("link_mail", LINK, 0, ORANGE)
    run("opponent", 0, 1, ORANGE)
    run("nugget", 0, 0, NUGGET)
    run("empty", 0, 0, NONE)
end

local function trades()
    local anim = call("Alloc", 0x800)
    emu:write32(S.sTradeAnim, anim)
    local keep = call("Alloc", MON_SIZE)
    copy(party(0), keep, MON_SIZE)

    local function setup(playerItem, playerId, partnerItem, partnerId)
        clearRecords()
        copy(keep, party(0), MON_SIZE)
        copy(keep, enemy(0), MON_SIZE)
        holdMail(0, playerItem, playerId)
        set(enemy(0), HELD, partnerItem)
        set(enemy(0), MAIL, partnerId)
        for i = 0, PARTY_SIZE * MAIL_SIZE - 1 do emu:write8(S.gLinkPartnerMail + i, 0) end
        emu:write16(S.gLinkPartnerMail + 0x20, HARBOR)
    end
    local function trade(name)
        local block = hashBytes(sb1(), 0x3D68)
        call("TradeMons", 0, 0)
        log(name .. "_mon0", mon(0))
        log(name .. "_records", records())
        log(name .. "_block_unchanged", block == hashBytes(sb1(), 0x3D68) and 1 or 0)
    end

    setup(ORANGE, 0, HARBOR, 0)
    setRecord(0, ORANGE)
    for i = 0, 0x1F do emu:write8(S.gLinkPartnerMail + i, i + 1) end -- the message
    trade("trade_valid")
    log("trade_valid_copied",
        hex(S.gLinkPartnerMail, MAIL_SIZE) == hex(record(mailId(0) % MAIL_COUNT), MAIL_SIZE) and 1 or 0)

    -- A usable record that cannot be attached: the partner's record 0 is Harbor
    -- Mail. One party and one PC record are already in use.
    local function refused(name, partnerItem, full)
        setup(NONE, NO_MAIL, partnerItem, 0)
        if full then
            for id = 0, PARTY_SIZE - 1 do setRecord(id, ORANGE) end
        else
            setRecord(1, ORANGE)
        end
        setRecord(PARTY_SIZE, HARBOR)
        local before = recordBytes()
        trade(name)
        log(name .. "_records_unchanged", before == recordBytes() and 1 or 0)
    end
    if S.HasFreePartyMailRecord then
        refused("trade_mismatch_berry", CHERI)
        refused("trade_mismatch_mail", ORANGE)
        refused("trade_noroom", HARBOR, true)
    end

    setup(NONE, NO_MAIL, HARBOR, 40) -- partner index outside its six records
    trade("trade_badpartner")

    setup(NONE, NO_MAIL, HARBOR, 1) -- partner record 1 holds no Mail
    trade("trade_emptypartner")

    setup(ORANGE, 40, NONE, NO_MAIL) -- our index is outside every record
    local beyond = hex(record(40), MAIL_SIZE)
    trade("trade_badsent")
    log("trade_badsent_beyond_unchanged", beyond == hex(record(40), MAIL_SIZE) and 1 or 0)

    -- A stale index that now names another party Pokemon's Mail.
    setup(CHERI, 2, NONE, NO_MAIL)
    setRecord(2, ORANGE)
    holdMail(1, ORANGE, 2)
    trade("trade_notowner")
    holdMail(1, NONE, NO_MAIL)
    copy(keep, party(0), MON_SIZE)
end

local function daycare()
    local slot = call("Alloc", 0x100)
    local function deposit(name, id, recordItem)
        clearRecords()
        if recordItem then setRecord(id % MAIL_COUNT, recordItem) end
        for i = 0, 0xFF do emu:write8(slot + i, 0) end
        holdMail(1, ORANGE, id)
        log(name .. "_records_before", records())
        call("StorePokemonInDaycare", party(1), slot)
        log(name .. "_daycare_item", emu:read16(slot + 80 + 0x20))
        log(name .. "_records_after", records())
        call("ScriptGiveMon", MEWTWO, 100) -- refill the slot
    end
    deposit("daycare_valid", 1, ORANGE)
    deposit("daycare_unbacked", 40, nil)
    deposit("daycare_pcindex", 7, ORANGE)
end

-- The repair must go by the saved party, not by a temporary one in RAM.
local function temporaryParty()
    if not S.RepairStrandedPartyMail then return end
    clearRecords()
    holdMail(1, ORANGE, 2)
    setRecord(2, ORANGE)
    setRecord(4, HARBOR) -- stranded
    call("SavePlayerParty")
    call("ZeroPlayerPartyMons")
    call("RepairStrandedPartyMail")
    log("swapped_records", records())
end

---------------------------------------------------------------------------
-- Repair of a save that already holds stranded records
---------------------------------------------------------------------------
local function logKeptRecords(prefix)
    log(prefix .. "_record2", hex(record(2), MAIL_SIZE))
    log(prefix .. "_record6", hex(record(6), MAIL_SIZE))
end

local function repair()
    newGame()
    clearRecords()
    holdMail(0, CHERI, 0) -- what Recycle after Knock Off leaves behind
    setRecord(0, ORANGE)
    setRecord(1, HARBOR) -- no Pokemon refers to it
    holdMail(1, ORANGE, 2) -- valid Mail, which must survive
    setRecord(2, ORANGE)
    holdMail(2, HARBOR, 40) -- Mail item with an index outside every record
    setRecord(3, NUGGET) -- not a Mail record at all
    setRecord(PARTY_SIZE, ORANGE) -- PC Mail, which must survive
    snapshot("after")
    logKeptRecords("after")
    save()
end

local function logic()
    newGame()
    validation()
    recycleCases()
    trades()
    daycare()
    temporaryParty()
end

---------------------------------------------------------------------------
local main = coroutine.create(function()
    wait(1)
    for i, byte in ipairs(CFG.stub) do emu:write8(STUB + i - 1, byte) end
    if CFG.phase:find("^reload") then
        loadSave()
        snapshot("reload")
        logKeptRecords("reload")
        -- Write the repaired state back, for the next load to read.
        if CFG.phase == "reload" and CFG.scenario:find("^repair") then save() end
    elseif CFG.scenario == "repair" then repair()
    elseif CFG.scenario == "battle_mail" then battle(ORANGE)
    elseif CFG.scenario == "battle_nugget" then battle(NUGGET)
    elseif CFG.scenario == "menus" then menus()
    elseif CFG.scenario == "invalid" then invalid()
    elseif CFG.scenario == "mailbox_full" then fullMailbox()
    elseif CFG.scenario == "logic" then logic()
    end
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
