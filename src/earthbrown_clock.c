#include "global.h"

#ifdef EARTHBROWN

#include "earthbrown_clock.h"
#include "earthbrown_rtc.h"
#include "link.h"
#include "main.h"

// The clock keeps the current time in the save block, so every save records it.
//
// With a working cartridge RTC the time is RTC + offset, so it also passes while
// the console is off. The player's adjustments change the offset, never the
// chip. Without one, the game counts frames and resumes from the saved time.
//
// Changes of source never move the time backwards on their own:
// - RTC missing or invalid: count frames from the time already shown.
// - RTC back after that: follow the old offset again if it has caught up with
//   the time counted. If not, keep that time and take a new offset.
// - RTC behind its last reading (reset or replaced), or frozen: keep the time
//   shown, take a new offset from the reading, and ask the player to check.
//
// The cartridge port is left alone from the opening of a link until shortly
// after it closes, and frames are counted meanwhile.

#define CLOCK_SIGNATURE 0x4B43 // also the layout version

#define CLOCK_FLAG_OFFSET_VALID (1 << 0)
#define CLOCK_FLAG_ON_RTC       (1 << 1) // the last reading was good
#define CLOCK_FLAG_CHECK_TIME   (1 << 2) // time may have been lost

#define SECONDS_PER_DAY (24 * 60 * 60)

#define FRAMES_PER_SYNC 30
// A running chip changes every second. The margin is for fast-forward, where
// many frames pass in each real second.
#define STALE_FRAMES 3600
// The chip and the frame counter each count whole seconds.
#define RTC_RESOLUTION 1
// Frames to stay off the port after a link closes. The adapter is still being
// powered down, and a session can close and reopen, as going into a battle does.
#define LINK_SETTLE_FRAMES 120

// One frame is 280896 cycles of the 2^24 Hz system clock.
#define CYCLES_PER_FRAME  280896
#define CYCLES_PER_SECOND 16777216

STATIC_ASSERT(sizeof(struct EarthBrownClock) == 16, EarthBrownClockSize);
STATIC_ASSERT(offsetof(struct SaveBlock2, gcnLinkFlags) == 0xA8, EarthBrownClockKeepsSaveBlock2Layout);

// None of this is saved.
static EWRAM_DATA bool8 sRunning = FALSE;    // a game is in progress
static EWRAM_DATA bool8 sUsingRtc = FALSE;   // the RTC is driving the time
static EWRAM_DATA bool8 sHaveReading = FALSE;
static EWRAM_DATA u32 sLastReading = 0;
static EWRAM_DATA u32 sLastVBlank = 0;
static EWRAM_DATA u32 sCycles = 0;           // part of a second not yet counted
static EWRAM_DATA u32 sSyncFrames = 0;
static EWRAM_DATA u32 sStaleFrames = 0;      // frames since the reading changed
static EWRAM_DATA u32 sLinkSettleFrames = 0; // left before the port is used again

static struct EarthBrownClock *GetClock(void)
{
    return &gSaveBlock2Ptr->earthBrownClock;
}

bool32 EarthBrownClock_IsSet(void)
{
    return GetClock()->signature == CLOCK_SIGNATURE;
}

bool32 EarthBrownClock_GetTime(struct ClockTime *time)
{
    u32 seconds = EarthBrownClock_IsSet() ? GetClock()->localSeconds : 0;

    time->day = seconds / SECONDS_PER_DAY;
    seconds %= SECONDS_PER_DAY;
    time->hour = seconds / 3600;
    time->minute = seconds / 60 % 60;
    time->second = seconds % 60;
    return EarthBrownClock_IsSet();
}

u8 EarthBrownClock_GetPeriodForHour(u32 hour)
{
    if (hour < HOUR_MORNING_START || hour >= HOUR_NIGHT_START)
        return TIME_OF_DAY_NIGHT;
    if (hour < HOUR_DAY_START)
        return TIME_OF_DAY_MORNING;
    if (hour < HOUR_EVENING_START)
        return TIME_OF_DAY_DAY;
    return TIME_OF_DAY_EVENING;
}

u8 EarthBrownClock_GetPeriod(void)
{
    struct ClockTime time;

    if (!EarthBrownClock_GetTime(&time))
        return TIME_OF_DAY_UNSET;
    return EarthBrownClock_GetPeriodForHour(time.hour);
}

bool32 EarthBrownClock_IsUsingRtc(void)
{
    return sUsingRtc;
}

bool32 EarthBrownClock_NeedsCheck(void)
{
    return EarthBrownClock_IsSet() && (GetClock()->flags & CLOCK_FLAG_CHECK_TIME) != 0;
}

static void Advance(u32 frames)
{
    sCycles += frames * CYCLES_PER_FRAME;
    GetClock()->localSeconds += sCycles / CYCLES_PER_SECOND;
    sCycles %= CYCLES_PER_SECOND;
}

static void DropToSoftware(void)
{
    struct EarthBrownClock *clock = GetClock();

    if (clock->flags & CLOCK_FLAG_ON_RTC)
    {
        clock->flags &= ~CLOCK_FLAG_ON_RTC;
        clock->flags |= CLOCK_FLAG_CHECK_TIME;
    }
    sUsingRtc = FALSE;
}

// The remote-players flag is set only once partners have exchanged data. The
// session flag covers everything from the opening of the link to its closing.
static bool32 IsLinkActive(void)
{
    return gReceivedRemoteLinkPlayers || IsLinkSessionOpen();
}

// Every RTC access checks this: a transaction turns interrupts off, which a
// link must not wait for.
static bool32 CanUseRtc(void)
{
    return !IsLinkActive() && sLinkSettleFrames == 0;
}

// The chip has moved on from its last good reading. Follow the offset, unless the
// chip saw less time pass than the game has counted since then: keep the count
// and take a new offset, so the time never goes back.
static void FollowRtc(struct EarthBrownClock *clock, u32 now)
{
    u32 counted = clock->localSeconds - (clock->rtcLastSeconds + clock->rtcOffset);
    u32 passed = now - clock->rtcLastSeconds;
    u32 missed = 0;

    if (counted > passed)
    {
        missed = counted - passed;
        clock->rtcOffset = clock->localSeconds - now;
    }
    else
    {
        clock->localSeconds = now + clock->rtcOffset;
    }

    // Back after an outage, with the outage accounted for.
    if (!(clock->flags & CLOCK_FLAG_ON_RTC) && missed <= RTC_RESOLUTION)
        clock->flags &= ~CLOCK_FLAG_CHECK_TIME;
}

// isLoad: the save was just loaded, so the time in it has not advanced yet.
static void Sync(bool32 isLoad)
{
    struct EarthBrownClock *clock = GetClock();
    struct EarthBrownRtcRaw raw;
    u32 now;

    if (!CanUseRtc())
        return;

    EarthBrownRtc_Read(&raw);
    if (!EarthBrownRtc_Decode(&raw, &now))
    {
        DropToSoftware();
        sHaveReading = FALSE;
        return;
    }

    if (!isLoad && sHaveReading && now == sLastReading)
        return;

    if ((clock->flags & CLOCK_FLAG_OFFSET_VALID) && now > clock->rtcLastSeconds)
    {
        FollowRtc(clock, now);
    }
    else if (isLoad || now != clock->rtcLastSeconds || !(clock->flags & CLOCK_FLAG_OFFSET_VALID))
    {
        if ((clock->flags & CLOCK_FLAG_OFFSET_VALID) && now < clock->rtcLastSeconds)
            clock->flags |= CLOCK_FLAG_CHECK_TIME;
        clock->rtcOffset = clock->localSeconds - now;
        clock->flags |= CLOCK_FLAG_OFFSET_VALID;
    }

    clock->rtcLastSeconds = now;
    clock->flags |= CLOCK_FLAG_ON_RTC;
    sUsingRtc = TRUE;
    sHaveReading = TRUE;
    sLastReading = now;
    sStaleFrames = 0;
}

void EarthBrownClock_Refresh(void)
{
    if (EarthBrownClock_IsSet())
        Sync(FALSE);
}

// The player's confirmed time. This is also the way to recover a chip that has
// lost its own: that is the only case in which the chip is written.
void EarthBrownClock_SetTime(u32 hour, u32 minute)
{
    struct EarthBrownClock *clock = GetClock();
    struct EarthBrownRtcRaw raw;
    u32 day = 0;
    u32 now;
    bool32 good;

    if (EarthBrownClock_IsSet())
        day = clock->localSeconds / SECONDS_PER_DAY;

    clock->signature = CLOCK_SIGNATURE;
    clock->flags = 0;
    clock->localSeconds = day * SECONDS_PER_DAY + hour * 3600 + minute * 60;
    clock->rtcOffset = 0;
    clock->rtcLastSeconds = 0;
    sCycles = 0;
    sSyncFrames = 0;

    // Count frames from the new time. With no offset, the next reading after the
    // link takes one from it. A chip that lost its power is not reset here.
    if (!CanUseRtc())
    {
        sUsingRtc = FALSE;
        return;
    }

    EarthBrownRtc_Read(&raw);
    good = EarthBrownRtc_Decode(&raw, &now);
    if (!good && EarthBrownRtc_NeedsInit(&raw))
    {
        EarthBrownRtc_Init();
        EarthBrownRtc_Read(&raw);
        good = EarthBrownRtc_Decode(&raw, &now);
        sHaveReading = FALSE;
    }

    // Still the same frozen reading: stay on the frame counter.
    if (good && !(sHaveReading && !sUsingRtc && now == sLastReading))
    {
        clock->rtcOffset = clock->localSeconds - now;
        clock->rtcLastSeconds = now;
        clock->flags = CLOCK_FLAG_OFFSET_VALID | CLOCK_FLAG_ON_RTC;
        sUsingRtc = TRUE;
        sHaveReading = TRUE;
        sLastReading = now;
        sStaleFrames = 0;
    }
    else
    {
        sUsingRtc = FALSE;
        if (!good)
            sHaveReading = FALSE;
    }
}

static void Start(void)
{
    sRunning = TRUE;
    sUsingRtc = FALSE;
    sHaveReading = FALSE;
    sLastVBlank = gMain.vblankCounter2;
    sCycles = 0;
    sSyncFrames = 0;
    sStaleFrames = 0;
    sLinkSettleFrames = 0;
}

void EarthBrownClock_OnNewGame(void)
{
    CpuFill16(0, GetClock(), sizeof(struct EarthBrownClock));
    Start();
}

void EarthBrownClock_OnContinue(void)
{
    Start();
    if (EarthBrownClock_IsSet())
        Sync(TRUE);
}

void EarthBrownClock_Update(void)
{
    u32 frames;

    if (!sRunning)
        return;

    frames = gMain.vblankCounter2 - sLastVBlank;
    sLastVBlank = gMain.vblankCounter2;

    if (IsLinkActive())
        sLinkSettleFrames = LINK_SETTLE_FRAMES;
    else if (sLinkSettleFrames > frames)
        sLinkSettleFrames -= frames;
    else
        sLinkSettleFrames = 0;

    if (!EarthBrownClock_IsSet())
        return;
    if (frames > STALE_FRAMES)
        frames = STALE_FRAMES;

    // Keep the cartridge port quiet around a link.
    if (!CanUseRtc())
    {
        Advance(frames);
        return;
    }

    if (!sUsingRtc)
        Advance(frames);

    sSyncFrames += frames;
    if (sSyncFrames >= FRAMES_PER_SYNC)
    {
        sSyncFrames = 0;
        Sync(FALSE);
    }

    if (sUsingRtc)
    {
        sStaleFrames += frames;
        if (sStaleFrames >= STALE_FRAMES)
        {
            // The chip has stopped. Count the time spent finding that out.
            Advance(STALE_FRAMES);
            GetClock()->flags &= ~CLOCK_FLAG_OFFSET_VALID;
            DropToSoftware();
        }
    }
}

#endif // EARTHBROWN
