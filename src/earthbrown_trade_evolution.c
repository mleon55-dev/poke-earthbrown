#include "global.h"

#ifdef EARTHBROWN

#include "earthbrown_trade_evolution.h"
#include "event_data.h"
#include "event_object_movement.h"
#include "evolution_scene.h"
#include "fieldmap.h"
#include "item.h"
#include "malloc.h"
#include "mail_data.h"
#include "main.h"
#include "metatile_behavior.h"
#include "overworld.h"
#include "pokedex.h"
#include "pokemon.h"
#include "pokemon_storage_system.h"
#include "script_movement.h"
#include "string_util.h"
#include "constants/event_object_movement.h"
#include "constants/event_objects.h"
#include "constants/flags.h"
#include "constants/hold_effects.h"
#include "constants/items.h"
#include "constants/maps.h"
#include "constants/pokemon.h"
#include "constants/region_map_sections.h"
#include "constants/species.h"

// Nina, the girl in Lavender Town, who trades her partner Pokémon for the player's lead
// one and then asks to trade back, so that the player's own Pokémon comes back as
// from a trade and can evolve.
//
// SaveBlock1.earthBrownTradeBack is inside the checksummed save block, so a save
// holds the party and the record together. While a trade is pending it keeps the
// player's Pokémon whole, as a party record, and the player holds the girl's
// partner, known by its personality and OT ID. Otherwise it keeps her partner,
// as a box record. Each record is moved, never rebuilt, and is cleared by the
// same special that puts it into the party.
//
// The partner starts as a Meowth nicknamed Biscuit. She keeps whatever comes
// back to her: the same Pokémon with what it gained, or a replacement.
//
// If the player no longer has the partner, she storms off, once per pending
// trade. FLAG_EB_NINA_TIER_* counts the times over the life of the save, and the
// wait doubles each time up to the third. She leaves a note, and the player says
// sorry when she is back before the trade can go on.

#define TRADE_BACK_SIGNATURE 0x4254

#define PATH_MAX       48

STATIC_ASSERT(sizeof(struct EarthBrownTradeBack) == 0xC4, EarthBrownTradeBackSize);
// Where trades pending from before the later fields keep their record.
STATIC_ASSERT(offsetof(struct EarthBrownTradeBack, original) == 0x08, EarthBrownTradeBackOriginal);
STATIC_ASSERT(offsetof(struct SaveBlock1, earthBrownTradeBack) == 0x348C, EarthBrownTradeBackOffset);
STATIC_ASSERT(offsetof(struct SaveBlock1, ramScript) == 0x361C, EarthBrownTradeBackKeepsSaveBlock1Layout);
STATIC_ASSERT(sizeof(struct SaveBlock1) == 0x3D68, EarthBrownTradeBackKeepsSaveBlock1Size);
// The longest wait fits the counter.
STATIC_ASSERT(EB_TRADE_COOLDOWN_STEPS << (EB_TRADE_MAX_TIER - 1) <= 0xFFFF, EarthBrownTradeBackWaitFits);

extern const struct Evolution gEvolutionTable[][EVOS_PER_MON];

// The OT of a new Biscuit. One made before she had this name keeps its own.
static const u8 sTraderName[] = _("NINA");
static const u8 sFirstPartnerName[] = _("BISCUIT");

// By the number of times she has stormed off.
static const u8 sWaitSteps[EB_TRADE_MAX_TIER][7] = {_("5,376"), _("10,752"), _("21,504")};
static const u8 sShameNote1[] = _("NINA left without her friend.\nWalk 5,376 steps, then see her in\nLAVENDER's POKéMON CENTER.");
static const u8 sShameNote2[] = _("NINA left without her friend again.\nWalk 10,752 steps, then see her in\nLAVENDER's POKéMON CENTER.");
static const u8 sShameNote3[] = _("NINA's gone. How many times do we\nhave to do this, old man? Walk\n21,504 steps, then go to LAVENDER.");
static const u8 *const sShameNotes[EB_TRADE_MAX_TIER] = {sShameNote1, sShameNote2, sShameNote3};

static EWRAM_DATA u8 sExitMovement[PATH_MAX + 1] = {0};

static void CB2_StartTradeEvolution(void);

static struct EarthBrownTradeBack *GetTradeBack(void)
{
    return &gSaveBlock1Ptr->earthBrownTradeBack;
}

static bool32 IsTradePending(void)
{
    return GetTradeBack()->signature == TRADE_BACK_SIGNATURE;
}

static u32 GetPartnerOtId(void)
{
    struct EarthBrownTradeBack *trade = GetTradeBack();

    return (trade->flags & EB_TRADE_FLAG_OT_ID) ? trade->otId : EB_TRADE_OT_ID;
}

static void BufferNickname(struct Pokemon *mon, u8 *dest)
{
    GetMonData(mon, MON_DATA_NICKNAME, dest);
    StringGet_Nickname(dest);
}

static void BufferBoxNickname(struct BoxPokemon *mon, u8 *dest)
{
    GetBoxMonData(mon, MON_DATA_NICKNAME, dest);
    StringGet_Nickname(dest);
}

// Whether this is the girl's partner, which the player holds during a trade,
// whatever its level, name or species by now.
static bool32 IsPartner(struct BoxPokemon *mon)
{
    return GetBoxMonData(mon, MON_DATA_SANITY_HAS_SPECIES)
        && GetBoxMonData(mon, MON_DATA_PERSONALITY) == GetTradeBack()->personality
        && GetBoxMonData(mon, MON_DATA_OT_ID) == GetPartnerOtId()
        && !GetBoxMonData(mon, MON_DATA_IS_EGG);
}

static struct BoxPokemon *FindStoredPartner(void)
{
    u32 box, i;

    for (box = 0; box < TOTAL_BOXES_COUNT; box++)
    {
        for (i = 0; i < IN_BOX_COUNT; i++)
        {
            if (IsPartner(&gPokemonStoragePtr->boxes[box][i]))
                return &gPokemonStoragePtr->boxes[box][i];
        }
    }
    return NULL;
}

static struct BoxPokemon *FindPartnerAtDayCare(void)
{
    u32 i;

    for (i = 0; i < DAYCARE_MON_COUNT; i++)
    {
        if (IsPartner(&gSaveBlock1Ptr->daycare.mons[i].mon))
            return &gSaveBlock1Ptr->daycare.mons[i].mon;
    }
    if (IsPartner(&gSaveBlock1Ptr->route5DayCareMon.mon))
        return &gSaveBlock1Ptr->route5DayCareMon.mon;
    return NULL;
}

// Special. Returns an EB_TRADE_STATUS_* result and changes nothing. When a trade
// is pending, STR_VAR_1 is the kept Pokémon's name and, if the partner can be
// found, STR_VAR_3 is the partner's. When the partner is in the party,
// VAR_0x8004 is its slot and STR_VAR_2 any item it holds.
u16 EarthBrown_GetTradeStatus(void)
{
    bool32 stormedOff = GetTradeBack()->flags & EB_TRADE_FLAG_STORMED_OFF;
    struct BoxPokemon *found;
    u32 i;
    u16 item;

    if (!IsTradePending())
        return EB_TRADE_STATUS_NONE;

    BufferNickname(&GetTradeBack()->original, gStringVar1);

    for (i = 0; i < gPlayerPartyCount; i++)
    {
        if (!IsPartner(&gPlayerParty[i].box))
            continue;
        gSpecialVar_0x8004 = i;
        BufferNickname(&gPlayerParty[i], gStringVar3);
        item = GetMonData(&gPlayerParty[i], MON_DATA_HELD_ITEM);
        if (item != ITEM_NONE)
        {
            CopyItemName(item, gStringVar2);
            return EB_TRADE_STATUS_HOLDING;
        }
        return stormedOff ? EB_TRADE_STATUS_FOUND : EB_TRADE_STATUS_HERE;
    }

    found = FindStoredPartner();
    if (found != NULL)
    {
        BufferBoxNickname(found, gStringVar3);
        return EB_TRADE_STATUS_IN_PC;
    }

    found = FindPartnerAtDayCare();
    if (found != NULL)
    {
        BufferBoxNickname(found, gStringVar3);
        return EB_TRADE_STATUS_IN_DAYCARE;
    }

    return stormedOff ? EB_TRADE_STATUS_STILL_GONE : EB_TRADE_STATUS_GONE;
}

static bool32 HasStoredPartner(void)
{
    return GetBoxMonData(&GetTradeBack()->partner, MON_DATA_SANITY_HAS_SPECIES);
}

// Special. Whether the lead Pokémon can be traded; STR_VAR_1 is its name and
// STR_VAR_2 the name of the Pokémon on offer.
u16 EarthBrown_CheckTradeLead(void)
{
    struct Pokemon *mon = &gPlayerParty[0];

    if (GetMonData(mon, MON_DATA_IS_EGG))
        return EB_TRADE_LEAD_EGG;
    BufferNickname(mon, gStringVar1);
    if (HasStoredPartner())
        BufferBoxNickname(&GetTradeBack()->partner, gStringVar2);
    else
        StringCopy(gStringVar2, sFirstPartnerName);
    // A fainted Pokémon stays fainted while kept, and could come back as the
    // party's only one.
    if (GetMonData(mon, MON_DATA_HP) == 0)
        return EB_TRADE_LEAD_FAINTED;
    // Mail lives outside the record, in a slot the party has to own.
    if (ItemIsMail(GetMonData(mon, MON_DATA_HELD_ITEM)) || GetMonData(mon, MON_DATA_MAIL) != MAIL_NONE)
        return EB_TRADE_LEAD_MAIL;
    return EB_TRADE_LEAD_OK;
}

static void CreateFirstPartner(struct Pokemon *mon)
{
    u8 metLocation = METLOC_IN_GAME_TRADE;
    u8 otGender = FEMALE;

    CreateMon(mon, EB_TRADE_SPECIES, EB_TRADE_LEVEL, USE_RANDOM_IVS, FALSE, 0, OT_ID_PRESET, EB_TRADE_OT_ID);
    SetMonData(mon, MON_DATA_NICKNAME, sFirstPartnerName);
    SetMonData(mon, MON_DATA_OT_NAME, sTraderName);
    SetMonData(mon, MON_DATA_OT_GENDER, &otGender);
    SetMonData(mon, MON_DATA_MET_LOCATION, &metLocation);
}

// Special. Keeps the lead Pokémon, which must have passed the check above, and
// puts the girl's partner in its place.
void EarthBrown_GiveTradePokemon(void)
{
    struct EarthBrownTradeBack *trade = GetTradeBack();
    struct Pokemon *mon = &gPlayerParty[0];
    u16 species;

    if (IsTradePending())
        return;

    trade->original = *mon;
    // As out of the PC, her partner comes with full HP and no status.
    if (HasStoredPartner())
        BoxMonToMon(&trade->partner, mon);
    else
        CreateFirstPartner(mon);
    CpuFill32(0, &trade->partner, sizeof(trade->partner));
    trade->personality = GetMonData(mon, MON_DATA_PERSONALITY);
    trade->otId = GetMonData(mon, MON_DATA_OT_ID);
    trade->flags = EB_TRADE_FLAG_OT_ID;
    trade->cooldownSteps = 0;
    trade->signature = TRADE_BACK_SIGNATURE;

    species = SpeciesToNationalPokedexNum(GetMonData(mon, MON_DATA_SPECIES));
    GetSetPokedexFlag(species, FLAG_SET_SEEN);
    HandleSetPokedexFlag(species, FLAG_SET_CAUGHT, trade->personality);
}

// Special. Whether the party slot in VAR_0x8004 may stand in for a lost partner.
// Buffers STR_VAR_1 the kept Pokémon's name, STR_VAR_3 the offered one's, and
// STR_VAR_2 its wrong level or the item it holds.
u16 EarthBrown_CheckTradeReplacement(void)
{
    struct Pokemon *mon = &gPlayerParty[gSpecialVar_0x8004];
    u16 item;
    u8 level;

    BufferNickname(&GetTradeBack()->original, gStringVar1);

    if (GetMonData(mon, MON_DATA_IS_EGG))
        return EB_TRADE_REPLACEMENT_EGG;
    if (GetMonData(mon, MON_DATA_SPECIES) != EB_TRADE_SPECIES)
        return EB_TRADE_REPLACEMENT_WRONG_SPECIES;

    level = GetMonData(mon, MON_DATA_LEVEL);
    if (level != EB_TRADE_LEVEL)
    {
        ConvertIntToDecimalStringN(gStringVar2, level, STR_CONV_MODE_LEFT_ALIGN, 3);
        return EB_TRADE_REPLACEMENT_WRONG_LEVEL;
    }

    item = GetMonData(mon, MON_DATA_HELD_ITEM);
    if (item != ITEM_NONE)
    {
        CopyItemName(item, gStringVar2);
        return EB_TRADE_REPLACEMENT_HOLDING;
    }

    BufferNickname(mon, gStringVar3);
    return EB_TRADE_REPLACEMENT_OK;
}

// Special. Puts the kept Pokémon into the party slot in VAR_0x8004. The partner
// or replacement that was there is now the girl's partner.
void EarthBrown_ReturnTradePokemon(void)
{
    struct EarthBrownTradeBack *trade = GetTradeBack();
    struct Pokemon *mon;
    struct BoxPokemon partner;

    if (!IsTradePending() || gSpecialVar_0x8004 >= gPlayerPartyCount)
        return;

    mon = &gPlayerParty[gSpecialVar_0x8004];
    partner = mon->box;
    *mon = trade->original;
    CpuFill32(0, trade, sizeof(*trade));
    trade->partner = partner;
}

// Special. Whether she is still away after storming off.
u16 EarthBrown_IsTradeGirlAway(void)
{
    return IsTradePending() && GetTradeBack()->cooldownSteps != 0;
}

static u32 GetOffenseTier(void)
{
    return FlagGet(FLAG_EB_NINA_TIER_LOW) | (FlagGet(FLAG_EB_NINA_TIER_HIGH) << 1);
}

static void SetOffenseTier(u32 tier)
{
    if (tier & 1)
        FlagSet(FLAG_EB_NINA_TIER_LOW);
    else
        FlagClear(FLAG_EB_NINA_TIER_LOW);
    if (tier & 2)
        FlagSet(FLAG_EB_NINA_TIER_HIGH);
    else
        FlagClear(FLAG_EB_NINA_TIER_HIGH);
}

// Which of the per-tier strings applies.
static u32 GetTierIndex(void)
{
    u32 tier = GetOffenseTier();

    return tier == 0 ? 0 : tier - 1;
}

// Special. Counts this time and starts the wait, as she leaves. Does nothing if
// she has already stormed off over the pending trade.
void EarthBrown_StartTradeCooldown(void)
{
    struct EarthBrownTradeBack *trade = GetTradeBack();
    u32 tier;

    if (!IsTradePending() || (trade->flags & EB_TRADE_FLAG_STORMED_OFF))
        return;

    tier = GetOffenseTier();
    if (tier < EB_TRADE_MAX_TIER)
        tier++;
    SetOffenseTier(tier);
    trade->flags |= EB_TRADE_FLAG_STORMED_OFF;
    trade->cooldownSteps = EB_TRADE_COOLDOWN_STEPS << (tier - 1);
}

// Special. Whether she is waiting to hear that the player is sorry.
u16 EarthBrown_IsApologyDue(void)
{
    u16 flags = GetTradeBack()->flags;

    return IsTradePending() && (flags & EB_TRADE_FLAG_STORMED_OFF) && !(flags & EB_TRADE_FLAG_APOLOGIZED);
}

// Special. Puts her note in the Key Items pocket if the player is due one.
// STR_VAR_1 is how long the wait was, for the script's words when it cannot.
u16 EarthBrown_GiveShameNote(void)
{
    if (!EarthBrown_IsApologyDue() || CheckBagHasItem(ITEM_SHAME_NOTE, 1))
        return EB_SHAME_NOTE_NOT_DUE;
    StringCopy(gStringVar1, sWaitSteps[GetTierIndex()]);
    return AddBagItem(ITEM_SHAME_NOTE, 1) ? EB_SHAME_NOTE_GIVEN : EB_SHAME_NOTE_NO_ROOM;
}

// Special. The note has done its work; the trade is still pending.
void EarthBrown_ApologizeToNina(void)
{
    if (!EarthBrown_IsApologyDue())
        return;
    GetTradeBack()->flags |= EB_TRADE_FLAG_APOLOGIZED;
    RemoveBagItem(ITEM_SHAME_NOTE, 1);
}

const u8 *EarthBrown_GetShameNoteDescription(void)
{
    return sShameNotes[GetTierIndex()];
}

// Called for each step the player takes.
void EarthBrown_CountTradeCooldownStep(void)
{
    struct EarthBrownTradeBack *trade = GetTradeBack();

    if (IsTradePending() && trade->cooldownSteps != 0)
        trade->cooldownSteps--;
}

static bool32 IsTileTaken(s16 x, s16 y)
{
    u32 i;

    for (i = 0; i < OBJECT_EVENTS_COUNT; i++)
    {
        const struct ObjectEvent *object = &gObjectEvents[i];

        if (!object->active || object->localId == LOCALID_CAMERA)
            continue;
        if ((object->currentCoords.x == x && object->currentCoords.y == y)
         || (object->previousCoords.x == x && object->previousCoords.y == y))
            return TRUE;
    }
    return FALSE;
}

// The middle of the front doorway, where the player steps out.
static bool32 IsFrontDoor(s16 x, s16 y)
{
    u32 i;

    if (!MetatileBehavior_IsSouthArrowWarp(MapGridGetMetatileBehaviorAt(x, y)))
        return FALSE;

    for (i = 0; i < gMapHeader.events->warpCount; i++)
    {
        const struct WarpEvent *warp = &gMapHeader.events->warps[i];

        if (warp->x + MAP_OFFSET == x && warp->y + MAP_OFFSET == y
         && warp->mapGroup == MAP_GROUP(MAP_LAVENDER_TOWN) && warp->mapNum == MAP_NUM(MAP_LAVENDER_TOWN))
            return TRUE;
    }
    return FALSE;
}

// Writes the movement of the shortest walk from the start tile to the front door
// around the walls, the stairs and whoever is standing there. from and queue
// have an entry for each tile. Returns the number of steps, 0 if there is no way
// that fits.
static u32 FindExitPath(u32 start, u8 elevation, u8 *from, u16 *queue)
{
    static const s8 sStep[][2] = {{0, 1}, {1, 0}, {-1, 0}, {0, -1}};
    static const u8 sAction[] = {
        MOVEMENT_ACTION_WALK_FAST_DOWN, MOVEMENT_ACTION_WALK_FAST_RIGHT,
        MOVEMENT_ACTION_WALK_FAST_LEFT, MOVEMENT_ACTION_WALK_FAST_UP,
    };
    s32 width = gMapHeader.mapLayout->width;
    s32 height = gMapHeader.mapLayout->height;
    u32 head = 0, tail = 0, length = 0, tile = start, i, j;

    from[start] = 1; // else 1 + the step that reached the tile
    queue[tail++] = start;

    while (head < tail)
    {
        tile = queue[head++];
        if (IsFrontDoor(tile % width + MAP_OFFSET, tile / width + MAP_OFFSET))
            break;

        for (i = 0; i < ARRAY_COUNT(sStep); i++)
        {
            s32 x = (s32)(tile % width) + sStep[i][0];
            s32 y = (s32)(tile / width) + sStep[i][1];
            u8 tileElevation;

            if (x < 0 || y < 0 || x >= width || y >= height || from[y * width + x])
                continue;
            if (MapGridGetCollisionAt(x + MAP_OFFSET, y + MAP_OFFSET)
             || IsTileTaken(x + MAP_OFFSET, y + MAP_OFFSET))
                continue;
            // Elevation 0 is the floor by the stairs; other heights are stairs.
            tileElevation = MapGridGetElevationAt(x + MAP_OFFSET, y + MAP_OFFSET);
            if (tileElevation != 0 && tileElevation != elevation)
                continue;
            from[y * width + x] = 1 + i;
            queue[tail++] = y * width + x;
        }
    }

    if (!IsFrontDoor(tile % width + MAP_OFFSET, tile / width + MAP_OFFSET))
        return 0;

    // Walk the path back to the start, then put it the right way round.
    while (tile != start)
    {
        if (length == PATH_MAX)
            return 0;
        i = from[tile] - 1;
        sExitMovement[length++] = sAction[i];
        tile -= sStep[i][1] * width + sStep[i][0];
    }
    for (i = 0, j = length - 1; length != 0 && i < j; i++, j--)
    {
        u8 action = sExitMovement[i];

        sExitMovement[i] = sExitMovement[j];
        sExitMovement[j] = action;
    }
    return length;
}

// Special. Runs her to the front door. The player can be on any side of her, and
// the others wander, so the way is found each time. The script waits for her.
void EarthBrown_TradeGirlRunsOut(void)
{
    u32 width = gMapHeader.mapLayout->width;
    u32 tiles = width * gMapHeader.mapLayout->height;
    // One block for the search: a queue entry, then a byte, for every tile.
    u32 size = (tiles * (sizeof(u16) + sizeof(u8)) + 3) & ~3;
    u32 length = 0;
    u8 objectEventId;

    if (TryGetObjectEventIdByLocalIdAndMap(LOCALID_LAVENDER_TRADE_GIRL, gSaveBlock1Ptr->location.mapNum,
                                           gSaveBlock1Ptr->location.mapGroup, &objectEventId))
        return;

    // A failed allocation stops the game on the retail assert, so ask first.
    if (HeapHasRoom(size))
    {
        const struct ObjectEvent *girl = &gObjectEvents[objectEventId];
        u32 start = (girl->currentCoords.y - MAP_OFFSET) * width + girl->currentCoords.x - MAP_OFFSET;
        u16 *queue = AllocZeroed(size);

        length = FindExitPath(start, girl->currentElevation, (u8 *)&queue[tiles], queue);
        Free(queue);
    }

    // With no room to search or no way through she stays put, and the script then
    // removes her.
    sExitMovement[length] = MOVEMENT_ACTION_STEP_END;
    ScriptMovement_StartObjectMovementScript(LOCALID_LAVENDER_TRADE_GIRL, gSaveBlock1Ptr->location.mapNum,
                                             gSaveBlock1Ptr->location.mapGroup, sExitMovement);
}

// A save made in the Center by an earlier EarthBrown build still holds the old
// woman who stood where the girl is.
static void RefreshTradeGirl(void)
{
    u32 i;
    u8 objectEventId;

    if (gSaveBlock1Ptr->location.mapGroup != MAP_GROUP(MAP_LAVENDER_TOWN_POKEMON_CENTER_1F)
     || gSaveBlock1Ptr->location.mapNum != MAP_NUM(MAP_LAVENDER_TOWN_POKEMON_CENTER_1F))
        return;

    for (i = 0; i < gMapHeader.events->objectEventCount; i++)
    {
        const struct ObjectEventTemplate *template = &gMapHeader.events->objectEvents[i];

        if (template->localId != LOCALID_LAVENDER_TRADE_GIRL)
            continue;
        gSaveBlock1Ptr->objectEventTemplates[i] = *template;
        if (!TryGetObjectEventIdByLocalIdAndMap(template->localId, gSaveBlock1Ptr->location.mapNum,
                                                gSaveBlock1Ptr->location.mapGroup, &objectEventId))
            gObjectEvents[objectEventId].graphicsId = template->graphicsId;
    }
}

// Called when a save is continued. An earlier EarthBrown build let her storm off
// without counting it or leaving a note: that was the first time, and the wait
// it saved is left as it is.
void EarthBrown_UpdateTradeSaveOnContinue(void)
{
    if (IsTradePending() && (GetTradeBack()->flags & EB_TRADE_FLAG_STORMED_OFF) && GetOffenseTier() == 0)
    {
        SetOffenseTier(1);
        EarthBrown_GiveShameNote();
    }
    RefreshTradeGirl();
}

// Special. Whether the party slot in VAR_0x8004 evolves as from a trade. Changes
// nothing in the party. Returns an EB_TRADE_EVO_* result and buffers the names
// its message needs: STR_VAR_1 the Pokémon, STR_VAR_2 the item it needs or is
// holding, STR_VAR_3 a second item that would also do.
//
// Eligibility and the used-up held item are decided by the retail
// GetEvolutionTargetSpecies, which removes the item as it answers. The check
// therefore asks about a copy, and only the evolution itself asks about the
// party Pokémon.
u16 EarthBrown_CheckTradeEvolution(void)
{
    struct Pokemon *mon = &gPlayerParty[gSpecialVar_0x8004];
    struct Pokemon copy;
    u16 species = GetMonData(mon, MON_DATA_SPECIES);
    u16 heldItem = GetMonData(mon, MON_DATA_HELD_ITEM);
    u16 items[2] = {ITEM_NONE, ITEM_NONE};
    bool8 tradeEvolves = FALSE;
    bool8 inKantoDex = FALSE;
    u16 target;
    u8 numItems = 0;
    u8 i;

    if (GetMonData(mon, MON_DATA_IS_EGG))
        return EB_TRADE_EVO_NOT_BY_TRADE;

    BufferNickname(mon, gStringVar1);

    for (i = 0; i < EVOS_PER_MON; i++)
    {
        const struct Evolution *evolution = &gEvolutionTable[species][i];

        if (evolution->method != EVO_TRADE && evolution->method != EVO_TRADE_ITEM)
            continue;
        tradeEvolves = TRUE;
        if (evolution->targetSpecies <= KANTO_SPECIES_END)
            inKantoDex = TRUE;
        if (evolution->method == EVO_TRADE_ITEM && numItems < ARRAY_COUNT(items))
            items[numItems++] = evolution->param;
    }

    if (!tradeEvolves)
        return EB_TRADE_EVO_NOT_BY_TRADE;

    copy = *mon;
    target = GetEvolutionTargetSpecies(&copy, EVO_MODE_TRADE, ITEM_NONE);

    // An Everstone stops the retail function before it looks at the table.
    if (target == SPECIES_NONE && ItemId_GetHoldEffect(heldItem) == HOLD_EFFECT_PREVENT_EVOLVE)
    {
        CopyItemName(heldItem, gStringVar2);
        return EB_TRADE_EVO_EVERSTONE;
    }

    // Retail starts the scene for a held-item evolution outside the Kanto
    // Pokédex and then stops it, keeping the item. Do not start it here.
    if (!IsNationalPokedexEnabled() && !inKantoDex)
        return EB_TRADE_EVO_NEEDS_NATIONAL_DEX;

    if (target == SPECIES_NONE)
    {
        CopyItemName(items[0], gStringVar2);
        if (numItems == 1)
            return EB_TRADE_EVO_NEEDS_ITEM;
        CopyItemName(items[1], gStringVar3);
        return EB_TRADE_EVO_NEEDS_EITHER_ITEM;
    }

    return EB_TRADE_EVO_OK;
}

// Special. Starts the evolution of the party slot in VAR_0x8004, which must
// have passed the check above. The script fades out first and waits.
void EarthBrown_StartTradeEvolution(void)
{
    CleanupOverworldWindowsAndTilemaps();
    SetMainCallback2(CB2_StartTradeEvolution);
}

static void CB2_StartTradeEvolution(void)
{
    u8 slot = gSpecialVar_0x8004;
    struct Pokemon *mon = &gPlayerParty[slot];
    // As after a link trade, this uses up the held item.
    u16 species = GetEvolutionTargetSpecies(mon, EVO_MODE_TRADE, ITEM_NONE);

    gCB2_AfterEvolution = CB2_ReturnToFieldContinueScriptPlayMapMusic;
    // A trade evolution cannot be stopped with B.
    EvolutionScene(mon, species, FALSE, slot);
}

#endif // EARTHBROWN
