-- Eevee's time-based evolutions, autorun inside mGBA 0.11. run.py splices this
-- into the clock test ahead of its runner, so the new game, Continue, saving,
-- the bedroom clock and the virtual RTC are the clock test's.
--
-- Rare Candy (from the Bag), wild battles (scripted, then fought with button
-- input), the evolution scene, cancelling it with B, setting the clock and
-- Continue are the game's own. The fixtures are:
--   * the party: ScriptGiveMon, then memory writes of friendship, EXP (one short
--     of the next level) and a met location of 0, so no location bonus applies.
--   * the National Pokédex, the party-menu flag and Rare Candies, by script call.
--   * a warp out of the bedroom for the outdoor cases.
--   * CFG.opts.at and the "boundary" phase only: the saved time is written as
--     the evolution check is entered, so the check reads exactly that second.
--   * the stock control only: a clock record written into SaveBlock2, which
--     FireRed does not read.
-- friendship and time are read back from memory as the check is entered.

local SPECIES_EEVEE, SPECIES_ESPEON, SPECIES_UMBREON, SPECIES_MAGIKARP = 133, 196, 197, 129
local MON_DATA_SPECIES, MON_DATA_EXP, MON_DATA_FRIENDSHIP = 11, 25, 32
local MON_DATA_MET_LOCATION, MON_DATA_LEVEL = 35, 56
local ITEM_RARE_CANDY, MOVE_TACKLE = 68, 33
local FLAG_SYS_POKEMON_GET = 0x828
local STARTMENU_BAG = 2
local EVO_MODE_NORMAL = 0
local SCRATCH = 0x0203FBE0 -- unused top of EWRAM, below the stub's mailbox

local function hms(h, m, s) return h * 3600 + m * 60 + (s or 0) end
local function clockName(seconds)
    return string.format("%02d:%02d:%02d", seconds % DAY // 3600, seconds % DAY // 60 % 60, seconds % 60)
end

local function hasTask(name) return S[name] and task(name) end

---------------------------------------------------------------------------
-- Watching the evolution check and the scene
---------------------------------------------------------------------------
local evolutionChecks, scenes = {}, {}
local atCheck -- seconds to write as the check is entered, or nil

-- Which of the four substructs holds species, held item, EXP and friendship.
local GROWTH_AT = {0, 0, 0, 0, 0, 0, 1, 1, 2, 3, 2, 3, 1, 1, 2, 3, 2, 3, 1, 1, 2, 3, 2, 3}

local function friendshipOf(mon)
    local personality, ot = emu:read32(mon), emu:read32(mon + 4)
    local word = emu:read32(mon + 32 + 12 * GROWTH_AT[personality % 24 + 1] + 8) ~ personality ~ ot
    return (word >> 8) & 0xFF
end

local function hookEvolution()
    emu:setBreakpoint(function()
        if emu:readRegister("r1") ~= EVO_MODE_NORMAL then return end
        local mon = emu:readRegister("r0")
        if atCheck then emu:write32(sb2() + CLOCK + 4, atCheck) end
        local r = record()
        evolutionChecks[#evolutionChecks + 1] = {slot = (mon - S.gPlayerParty) // 100,
            friendship = friendshipOf(mon), seconds = r.seconds, set = r.sig == SIGNATURE}
    end, S.GetEvolutionTargetSpecies)
    emu:setBreakpoint(function() scenes[#scenes + 1] = emu:readRegister("r1") end, S.EvolutionScene)
end

---------------------------------------------------------------------------
-- Fixtures
---------------------------------------------------------------------------
local function mon(slot) return S.gPlayerParty + 100 * slot end
local function get(slot, field) return call("GetMonData3", mon(slot), field, 0) end

local function put(slot, field, value)
    emu:write32(SCRATCH, value)
    call("SetMonData", mon(slot), field, SCRATCH)
end

local function prepare(nationalDex)
    call("FlagSet", FLAG_SYS_POKEMON_GET)
    if nationalDex ~= false then call("EnableNationalPokedex") end
    call("AddBagItem", ITEM_RARE_CANDY, 20)
end

-- A party of level 20 Eevee, one for each friendship listed.
local function party(friendships)
    call("ZeroPlayerPartyMons")
    for i, friendship in ipairs(friendships) do
        call("ScriptGiveMon", SPECIES_EEVEE, 20, 0)
        call("SetMonMoveSlot", mon(i - 1), MOVE_TACKLE, 0)
        for move = 1, 3 do call("SetMonMoveSlot", mon(i - 1), 0, move) end
        put(i - 1, MON_DATA_MET_LOCATION, 0)
        put(i - 1, MON_DATA_FRIENDSHIP, friendship)
        put(i - 1, MON_DATA_EXP, 21 ^ 3 - 1) -- one short of level 21 (Medium Fast)
    end
end

---------------------------------------------------------------------------
-- The two ways to level up
---------------------------------------------------------------------------
local function fieldIdle() return idle() and not hasTask("Task_StartMenuHandleInput") end
local function bagReady() return isCb2("CB2_BagMenuRun") and hasTask("Task_BagMenu_HandleInput") end
local function evolving() return isCb2("CB2_EvolutionSceneUpdate") end

-- Sit through the evolution scene. With cancel, B is held until the game has
-- taken it; otherwise A advances the text, which never cancels.
local function throughScene(cancel, done)
    if cancel then
        emu:setKeys(B)
        wait(1200)
        emu:setKeys(0)
        wait(30)
    end
    for _ = 1, 200 do
        if done() then return end
        press(A, 40)
    end
    check(false, "the evolution scene did not end")
end

local function rareCandy(slot, cancel)
    waitFor("idle field", 900, fieldIdle)
    wait(20)
    press(START, 40)
    local found = false
    for _ = 1, 10 do
        if emu:read8(S.sStartMenuOrder + emu:read8(S.sStartMenuCursorPos)) == STARTMENU_BAG then
            found = true
            break
        end
        press(DOWN, 15)
    end
    check(found, "BAG not in the Start menu")
    press(A, 10)
    waitFor("the Bag", 900, bagReady)
    wait(60)
    press(A, 40) -- the Rare Candy, the only item
    press(A, 10) -- USE
    waitFor("the party menu", 900, function()
        return isCb2("CB2_UpdatePartyMenu") and hasTask("Task_HandleChooseMonInput")
    end)
    wait(90)
    for _ = 1, 8 do -- the cursor stays where it was last time
        if emu:read8(S.gPartyMenu + 9) == slot then break end
        press(DOWN, 20)
    end
    same(emu:read8(S.gPartyMenu + 9), slot, "party menu cursor")
    press(A, 60)
    for _ = 1, 80 do
        if evolving() or bagReady() then break end
        press(A, 40)
    end
    check(evolving() or bagReady(), "neither the Bag nor an evolution followed the Rare Candy")
    if evolving() then
        throughScene(cancel, bagReady)
    end
    wait(60)
    for _ = 1, 12 do
        if fieldIdle() then break end
        press(B, 40)
    end
    settle()
end

local function wildBattle(cancel)
    settle()
    call("CreateScriptedWildMon", SPECIES_MAGIKARP, 5, 0) -- knows only Splash
    call("StartScriptedWildBattle")
    waitFor("the battle", 1500, function() return isCb2("BattleMainCB2") end)
    for _ = 1, 200 do
        if evolving() or isCb2("CB2_Overworld") then break end
        press(A, 40)
    end
    check(evolving() or isCb2("CB2_Overworld"), "the battle did not end")
    if evolving() then
        throughScene(cancel, function() return isCb2("CB2_Overworld") end)
    end
    wait(120)
    settle()
end

-- Level the Eevee in a slot and check what became of it.
-- want: friendship at the check, the species after it, and whether the scene ran.
local function levelUp(label, how, slot, want)
    local level, checksBefore, scenesBefore = get(slot, MON_DATA_LEVEL), #evolutionChecks, #scenes
    if how == "candy" then rareCandy(slot, want.cancel) else wildBattle(want.cancel) end
    same(get(slot, MON_DATA_LEVEL), level + 1, "level after " .. label)
    same(#evolutionChecks - checksBefore, 1, "evolution checks for " .. label)
    local seen = evolutionChecks[#evolutionChecks]
    local species = get(slot, MON_DATA_SPECIES)
    local scene = #scenes > scenesBefore and scenes[#scenes] or 0
    measure(label, string.format("%s, friendship %d, clock %s -> species %d%s", how, seen.friendship,
        seen.set and clockName(seen.seconds) or "unset", species,
        scene ~= 0 and species == SPECIES_EEVEE and " (scene for " .. scene .. " stopped)" or ""))
    same(seen.slot, slot, "party slot checked for " .. label)
    same(seen.friendship, want.friendship or 220, "friendship at the check for " .. label)
    same(species, want.species, "species after " .. label)
    same(scene, want.scene or (want.species ~= SPECIES_EEVEE and want.species or 0),
        "evolution scene for " .. label)
    return seen
end

-- A level-up at 220 adds 2 from a friendship of 200 or more.
local READY, SHORT = 218, 217

local function begin(friendships, nationalDex)
    if O.new then newGame() else continueGame() end
    prepare(nationalDex)
    if friendships then party(friendships) end
end

local function outdoors()
    local destination = CFG.maps.PALLET
    call("SetWarpDestination", destination % 256, destination // 256, 0xFFFFFFFF, 11, 9)
    call("DoWarp")
    waitFor("warp", 1200, function() return map() == destination end)
    settle()
    wait(120) -- the map name popup
end

---------------------------------------------------------------------------
-- Phases
---------------------------------------------------------------------------
-- Each boundary from both sides, by Rare Candy, one Eevee per time.
function PHASES.boundary()
    local cases = {
        {hms(4, 59, 59), SPECIES_UMBREON}, {hms(5, 0, 0), SPECIES_ESPEON},
        {hms(19, 59, 59), SPECIES_ESPEON}, {hms(20, 0, 0), SPECIES_UMBREON},
        {hms(23, 59, 59), SPECIES_UMBREON}, {hms(0, 0, 0), SPECIES_UMBREON},
    }
    begin({READY, READY, READY, READY, READY, READY})
    toClock()
    openToSet()
    setClock(12, 0)
    for i, case in ipairs(cases) do
        atCheck = DAY + case[1]
        local seen = levelUp("at_" .. clockName(case[1]):gsub(":", ""), "candy", i - 1, {species = case[2]})
        same(seen.seconds % DAY, case[1], "time at the check")
    end
end

-- 219 stays and 220 evolves, by day and by night.
function PHASES.friendship()
    begin({SHORT, READY, SHORT, READY})
    toClock()
    openToSet()
    setClock(12, 0)
    atCheck = hms(12, 0)
    levelUp("day_219", "candy", 0, {friendship = 219, species = SPECIES_EEVEE})
    levelUp("day_220", "candy", 1, {species = SPECIES_ESPEON})
    atCheck = hms(22, 0)
    levelUp("night_219", "candy", 2, {friendship = 219, species = SPECIES_EEVEE})
    levelUp("night_220", "candy", 3, {species = SPECIES_UMBREON})
    -- The same one step short in battle.
    party({SHORT})
    levelUp("night_219_battle", "battle", 0, {friendship = 219, species = SPECIES_EEVEE})
end

-- No clock: neither route evolves, indoors or outdoors.
function PHASES.unset()
    begin({READY})
    checkUnset("on a new game")
    levelUp("indoors_candy", "candy", 0, {species = SPECIES_EEVEE})
    party({READY})
    levelUp("indoors_battle", "battle", 0, {species = SPECIES_EEVEE})
    outdoors()
    party({READY})
    levelUp("outdoors_candy", "candy", 0, {species = SPECIES_EEVEE})
    party({READY})
    levelUp("outdoors_battle", "battle", 0, {species = SPECIES_EEVEE})
    checkUnset("after the level-ups")
end

-- The time set at the bedroom clock, on the job's clock source. Nothing writes
-- the time: day, then an adjustment to night.
function PHASES.source()
    begin({READY, READY})
    toClock()
    openToSet()
    setClock(12, 0)
    if rtc then checkOnRtc("after setting") else same(record().flags, 0, "flags without a chip") end
    levelUp("day", "candy", 0, {species = SPECIES_ESPEON})
    toClock()
    adjust(22, 0)
    if rtc then checkOnRtc("after adjusting") else same(record().flags, 0, "flags without a chip") end
    levelUp("night", "candy", 1, {species = SPECIES_UMBREON})
    if rtc then same(inits, 0, "chip resets") end
end

-- Set, wait a minute of play across a boundary, level up. Nothing writes the time.
function PHASES.crossing()
    begin({READY, READY, READY})
    toClock()
    openToSet()
    setClock(19, 59)
    local seen = levelUp("before_2000", "candy", 0, {species = SPECIES_ESPEON})
    between(seen.seconds % DAY, hms(19, 59), hms(19, 59, 59), "time of the first check")
    wait(3700)
    seen = levelUp("after_2000", "candy", 1, {species = SPECIES_UMBREON})
    between(seen.seconds % DAY, hms(20, 0), hms(20, 2), "time of the second check")
    toClock()
    adjust(4, 59)
    wait(3700)
    seen = levelUp("after_0500", "candy", 2, {species = SPECIES_ESPEON})
    between(seen.seconds % DAY, hms(5, 0), hms(5, 2), "time of the third check")
end

-- Battle EXP indoors and outdoors, day and night.
function PHASES.battles()
    begin()
    toClock()
    openToSet()
    setClock(12, 0)
    for _, place in ipairs({"indoors", "outdoors"}) do
        if place == "outdoors" then outdoors() end
        for _, time in ipairs({{"day", hms(12, 0), SPECIES_ESPEON}, {"night", hms(22, 0), SPECIES_UMBREON}}) do
            party({READY})
            atCheck = time[2]
            levelUp(place .. "_" .. time[1], "battle", 0, {species = time[3]})
        end
    end
    -- And the Rare Candy outdoors.
    party({READY, READY})
    atCheck = hms(12, 0)
    levelUp("outdoors_day_candy", "candy", 0, {species = SPECIES_ESPEON})
    atCheck = hms(22, 0)
    levelUp("outdoors_night_candy", "candy", 1, {species = SPECIES_UMBREON})
end

-- B during the scene, then another level.
function PHASES.cancel()
    begin({READY})
    toClock()
    openToSet()
    setClock(12, 0)
    atCheck = hms(12, 0)
    levelUp("candy_cancelled", "candy", 0, {species = SPECIES_EEVEE, scene = SPECIES_ESPEON, cancel = true})
    -- Friendship rose to 220 and 2 more is added by the next level.
    levelUp("candy_retry", "candy", 0, {friendship = 222, species = SPECIES_ESPEON})

    party({READY})
    atCheck = hms(22, 0)
    levelUp("battle_cancelled", "battle", 0, {species = SPECIES_EEVEE, scene = SPECIES_UMBREON, cancel = true})
    put(0, MON_DATA_EXP, 22 ^ 3 - 1) -- one short of level 22
    levelUp("battle_retry", "battle", 0, {friendship = 222, species = SPECIES_UMBREON})
end

-- FireRed's own rule, kept: without the National Pokédex the game stops an
-- evolution into anything past Mew.
function PHASES.nodex()
    begin({READY, READY}, false)
    toClock()
    openToSet()
    setClock(12, 0)
    atCheck = hms(12, 0)
    levelUp("day_no_national_dex", "candy", 0, {species = SPECIES_EEVEE, scene = SPECIES_ESPEON})
    atCheck = hms(22, 0)
    levelUp("night_no_national_dex", "candy", 1, {species = SPECIES_EEVEE, scene = SPECIES_UMBREON})
end

-- Set the clock and the party, then save.
function PHASES.keep()
    begin({READY, READY})
    toClock()
    openToSet()
    setClock(O.hour, O.minute)
    same(#evolutionChecks, 0, "evolution checks before saving")
    save()
end

-- Continue and level up on the restored time. Nothing writes the time.
function PHASES.restore()
    begin()
    same(isSet(), true, "clock set after Continue")
    -- Battle EXP goes to the lead; the second one gets the Rare Candy.
    local seen = levelUp("restored_battle", "battle", 0, {species = O.species})
    between(seen.seconds % DAY, hms(O.from, O.fromMinute), hms(O.from, O.fromMinute) + 600, "restored time")
    levelUp("restored_candy", "candy", 1, {species = O.species})
    if rtc then
        checkOnRtc("after Continue")
    else
        same(record().flags, 0, "flags without a chip")
    end
end

-- The same high-friendship setup on a game that must not evolve it, by day and
-- by night. The clock record is written where FireRed has unused bytes.
function PHASES.control()
    begin({READY, READY, READY, READY})
    local function setRecord(seconds)
        emu:write16(sb2() + CLOCK, SIGNATURE)
        emu:write16(sb2() + CLOCK + 2, 0)
        atCheck = seconds
        emu:write32(sb2() + CLOCK + 4, seconds)
    end
    setRecord(hms(12, 0))
    levelUp("day_candy", "candy", 0, {species = SPECIES_EEVEE})
    setRecord(hms(22, 0))
    levelUp("night_candy", "candy", 1, {species = SPECIES_EEVEE})
    party({READY})
    setRecord(hms(12, 0))
    levelUp("day_battle", "battle", 0, {species = SPECIES_EEVEE})
    party({READY})
    setRecord(hms(22, 0))
    levelUp("night_battle", "battle", 0, {species = SPECIES_EEVEE})
end

local clockPhase = PHASES[CFG.phase]
PHASES[CFG.phase] = function()
    hookEvolution()
    clockPhase()
end
