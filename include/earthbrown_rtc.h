#ifndef GUARD_EARTHBROWN_RTC_H
#define GUARD_EARTHBROWN_RTC_H

// Driver for the Seiko S-3511A real-time clock that Ruby, Sapphire and Emerald
// cartridges carry. EarthBrown only reads it; see src/earthbrown_rtc.c.

struct EarthBrownRtcRaw
{
    u8 year;      // BCD, 00-99 for 2000-2099
    u8 month;     // BCD
    u8 day;       // BCD
    u8 dayOfWeek;
    u8 hour;      // BCD
    u8 minute;    // BCD
    u8 second;    // BCD; bit 7 is the chip's test mode
    u8 status;
};

void EarthBrownRtc_Read(struct EarthBrownRtcRaw *raw);
bool32 EarthBrownRtc_Decode(const struct EarthBrownRtcRaw *raw, u32 *seconds);
bool32 EarthBrownRtc_NeedsInit(const struct EarthBrownRtcRaw *raw);
void EarthBrownRtc_Init(void);

#endif // GUARD_EARTHBROWN_RTC_H
