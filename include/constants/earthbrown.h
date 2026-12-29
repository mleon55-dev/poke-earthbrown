#ifndef GUARD_CONSTANTS_EARTHBROWN_H
#define GUARD_CONSTANTS_EARTHBROWN_H

// EarthBrown build settings, read by both C and event scripts. Only defines go
// here. The stock builds ignore them.

// The MysticTicket is the route to Ho-Oh and Lugia until their Johto encounters
// ship. 1 awards it after the Hall of Fame and offers Navel Rock on the
// Vermilion ferry. 0 does neither, including for a save that already holds the
// ticket. The return ferry from Navel Rock and the AuroraTicket are unaffected.
#define EARTHBROWN_MYSTIC_TICKET 1

// The in-game clock's periods and the hours at which they start. UNSET is what
// EarthBrownClock_GetPeriod returns until the player has set the clock.
#define TIME_OF_DAY_UNSET   0
#define TIME_OF_DAY_MORNING 1
#define TIME_OF_DAY_DAY     2
#define TIME_OF_DAY_EVENING 3
#define TIME_OF_DAY_NIGHT   4

#define HOUR_MORNING_START  5
#define HOUR_DAY_START      9
#define HOUR_EVENING_START 17
#define HOUR_NIGHT_START   20

// The Pokémon that Nina, the girl in Lavender Town, first offers. The dialogue names the species
// and level too. A replacement for a lost partner must match both, so keep them
// obtainable: Route 8's grass, next to the town, has Meowth at exactly this level.
#define EB_TRADE_SPECIES  SPECIES_MEOWTH
#define EB_TRADE_LEVEL    18
#define EB_TRADE_OT_ID    40618 // of the first one only

// How long she stays away after storming off the first time. It doubles for the
// second time and again for the third and any later one.
#define EB_TRADE_COOLDOWN_STEPS  5376
#define EB_TRADE_MAX_TIER        3

// SaveBlock1.earthBrownTradeBack.flags
#define EB_TRADE_FLAG_OT_ID        (1 << 0) // otId is set; else it is EB_TRADE_OT_ID
#define EB_TRADE_FLAG_STORMED_OFF  (1 << 1) // the tantrum has played for this trade
#define EB_TRADE_FLAG_APOLOGIZED   (1 << 2) // the player has said sorry since

// Results of the EarthBrown_GetTradeStatus special.
#define EB_TRADE_STATUS_NONE        0 // nothing pending
#define EB_TRADE_STATUS_HERE        1 // the girl's partner is in the party
#define EB_TRADE_STATUS_HOLDING     2 // the same, holding an item
#define EB_TRADE_STATUS_IN_PC       3
#define EB_TRADE_STATUS_IN_DAYCARE  4
#define EB_TRADE_STATUS_GONE        5
#define EB_TRADE_STATUS_FOUND       6 // HERE, after she stormed off
#define EB_TRADE_STATUS_STILL_GONE  7 // GONE, after she stormed off

// Results of the EarthBrown_GiveShameNote special.
#define EB_SHAME_NOTE_NOT_DUE  0 // nothing to remind of, or already held
#define EB_SHAME_NOTE_GIVEN    1
#define EB_SHAME_NOTE_NO_ROOM  2

// Results of the EarthBrown_CheckTradeLead special.
#define EB_TRADE_LEAD_OK       0
#define EB_TRADE_LEAD_EGG      1
#define EB_TRADE_LEAD_FAINTED  2
#define EB_TRADE_LEAD_MAIL     3

// Results of the EarthBrown_CheckTradeReplacement special.
#define EB_TRADE_REPLACEMENT_OK             0
#define EB_TRADE_REPLACEMENT_EGG            1
#define EB_TRADE_REPLACEMENT_WRONG_SPECIES  2
#define EB_TRADE_REPLACEMENT_WRONG_LEVEL    3
#define EB_TRADE_REPLACEMENT_HOLDING        4

// Results of the EarthBrown_CheckTradeEvolution special.
#define EB_TRADE_EVO_OK                  0
#define EB_TRADE_EVO_NOT_BY_TRADE        1
#define EB_TRADE_EVO_EVERSTONE           2
#define EB_TRADE_EVO_NEEDS_ITEM          3
#define EB_TRADE_EVO_NEEDS_EITHER_ITEM   4
#define EB_TRADE_EVO_NEEDS_NATIONAL_DEX  5

#endif // GUARD_CONSTANTS_EARTHBROWN_H
