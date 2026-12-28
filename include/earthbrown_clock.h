#ifndef GUARD_EARTHBROWN_CLOCK_H
#define GUARD_EARTHBROWN_CLOCK_H

#include "constants/earthbrown.h"

// EarthBrown's in-game clock. The functions exist in EarthBrown builds only.
// Read the time through GetTime and GetPeriod: they return the value the game
// keeps in the save block and never touch the cartridge hardware.

struct ClockTime
{
    u16 day; // days since the clock was first set
    u8 hour;
    u8 minute;
    u8 second;
};

bool32 EarthBrownClock_IsSet(void);
bool32 EarthBrownClock_GetTime(struct ClockTime *time); // FALSE and all zero until set
u8 EarthBrownClock_GetPeriod(void);                     // TIME_OF_DAY_*
u8 EarthBrownClock_GetPeriodForHour(u32 hour);
bool32 EarthBrownClock_IsUsingRtc(void);
bool32 EarthBrownClock_NeedsCheck(void);

void EarthBrownClock_SetTime(u32 hour, u32 minute);
void EarthBrownClock_Refresh(void);

void EarthBrownClock_OnNewGame(void);
void EarthBrownClock_OnContinue(void);
void EarthBrownClock_Update(void); // once per main loop

#endif // GUARD_EARTHBROWN_CLOCK_H
