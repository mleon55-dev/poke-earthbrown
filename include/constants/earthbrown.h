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

#endif // GUARD_CONSTANTS_EARTHBROWN_H
