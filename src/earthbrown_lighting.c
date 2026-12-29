#include "global.h"

#ifdef EARTHBROWN

#include "gflib.h"
#include "earthbrown_clock.h"
#include "earthbrown_lighting.h"
#include "field_weather.h"
#include "fieldmap.h"
#include "overworld.h"
#include "quest_log.h"

// The tint is applied to the colors on their way to palette RAM. The game's two
// palette buffers are never written, so weather, fades and palette loads work as
// before, repeated refreshes cannot build up, and daylight is the buffers as
// they are.
//
// Background palettes 13 to 15 hold the dialogue and menu windows, and are sent
// unchanged. Everything else on an outdoor map is tinted, sprites included.
//
// Windows light up at night. The house glass shares its
// three blues in palette 3 with ponds and Mart roofs, so on outdoor maps
// palette 3 is copied into palette 7, which no outdoor tileset uses, and the
// window tiles alone are drawn with it. By day the two are the same colors.
//
// Composing takes long enough that VBlank can come in the middle of it, so
// there are two tinted copies. VBlank only ever reads the last complete one
// while the other is composed, and one store then swaps them. Until the first
// is complete, palette RAM gets the faded buffer.
//
// The copies come from the heap and exist only while a tint is showing, so
// other screens and daytime play have the whole heap.

#define NUM_LIT_BG_PALETTES NUM_PALS_TOTAL // the tilesets' palettes
#define TINT_ONE            64             // a channel multiplier of 1.0
#define FRAMES_PER_STEP     2              // pace of a change seen on the field
#define GLOW_ONE            16             // windows fully lit

#define GLASS_PALETTE       3
#define WINDOW_PALETTE      NUM_PALS_IN_PRIMARY
#define GLASS_COLORS        ((1 << 10) | (1 << 11) | (1 << 12))
// Oak's lab has its own glass, in colors nothing else there uses.
#define LAB_PALETTE         9
#define LAB_GLASS_COLORS    ((1 << 8) | (1 << 9) | (1 << 10))

extern const struct Tileset gTileset_General;
extern const struct Tileset gTileset_PalletTown;
extern const struct Tileset gTileset_CeladonCity;
extern const struct Tileset gTileset_CinnabarIsland;
extern const struct Tileset gTileset_SaffronCity;
extern const struct Tileset gTileset_SeviiIslands123;
extern const struct Tileset gTileset_SeviiIslands45;
extern const struct Tileset gTileset_SeviiIslands67;

struct Lighting
{
    u16 lit[2][PLTT_BUFFER_SIZE]; // tinted copies: one complete, one to compose
    u16 source[PLTT_BUFFER_SIZE]; // the faded colors they were made from
    u16 channel[3][32];           // tinted red, green and blue, shifted into place
    u8 tint[3];                   // the period's tint as shown
    u8 built[3];                  // the same, weakened by any white fade
    u8 glow;                      // window light, 0 to GLOW_ONE
    u8 builtGlow;                 // the same, weakened by any white fade
    u8 frames;
    bool8 rebuild;                // recompose every palette
    const struct Tileset *tileset; // secondary tileset composed for
    const u16 *complete;          // the copy for palette RAM, NULL until the first
    u32 behind;                   // palettes in which the other copy is out of date
};

struct WindowTiles
{
    const struct Tileset *tileset;
    const u16 *tiles; // ascending
    u8 count;
};

// Tiles that are window glass when drawn with palette 3, found by looking at
// every metatile placed on an outdoor map.
static const u16 sGeneralWindows[] =
{
    196, 267, 269, 285, 292, 293, 385, 557, 558, 583, 584,
    599, 600, 611, 612, 613, 614, 627, 628, 629, 630,
};
static const u16 sCeladonWindows[] = {779, 782, 783, 798, 799};
static const u16 sCinnabarWindows[] = {746, 747, 762, 763};
static const u16 sSaffronWindows[] = {668, 669, 684, 685, 763, 764, 765};
static const u16 sSevii123Windows[] = {676, 677, 714, 715, 730, 731, 794, 795, 810, 811};
static const u16 sSevii4567Windows[] = {676, 677};

#define WINDOWS(tileset, tiles) {&tileset, tiles, ARRAY_COUNT(tiles)}

static const struct WindowTiles sSecondaryWindows[] =
{
    WINDOWS(gTileset_CeladonCity, sCeladonWindows),
    WINDOWS(gTileset_CinnabarIsland, sCinnabarWindows),
    WINDOWS(gTileset_SaffronCity, sSaffronWindows),
    WINDOWS(gTileset_SeviiIslands123, sSevii123Windows),
    WINDOWS(gTileset_SeviiIslands45, sSevii4567Windows),
    WINDOWS(gTileset_SeviiIslands67, sSevii4567Windows),
};

static const u8 sTints[][3] =
{
    [TIME_OF_DAY_UNSET]   = {TINT_ONE, TINT_ONE, TINT_ONE},
    [TIME_OF_DAY_MORNING] = {64, 59, 55}, // faint rose and gold
    [TIME_OF_DAY_DAY]     = {TINT_ONE, TINT_ONE, TINT_ONE},
    [TIME_OF_DAY_EVENING] = {64, 49, 35}, // amber
    [TIME_OF_DAY_NIGHT]   = {34, 38, 53}, // dim blue
};

static EWRAM_DATA struct Lighting *sLighting = NULL;
static EWRAM_DATA bool8 sFieldShown = FALSE; // at the last update

static bool32 IsFieldShown(void)
{
    return Overworld_IsFieldRunning()
        && IsMapTypeOutdoors(gMapHeader.mapType)
        && gQuestLogState < QL_STATE_PLAYBACK; // the recap has its own sepia
}

static void Release(void)
{
    struct Lighting *lighting = sLighting;

    if (lighting != NULL)
    {
        sLighting = NULL; // VBlank must not see it from here on
        Free(lighting);
    }
}

// How white the screen has been faded. Color 0 of background palette 0 is black
// on every map, so anything in all three channels is a fade or flash, and the
// tint backs off to let white stay white.
static u32 GetWhiteness(void)
{
    u32 color = gPlttBufferFaded[0];
    u32 r = color & 31;
    u32 g = (color >> 5) & 31;
    u32 b = (color >> 10) & 31;

    return min(r, min(g, b));
}

static void BuildChannels(struct Lighting *lighting)
{
    u32 whiteness = GetWhiteness();
    u32 glow = lighting->glow * (31 - whiteness) / 31;
    u32 i, value;

    if (glow != lighting->builtGlow || gMapHeader.mapLayout->secondaryTileset != lighting->tileset)
    {
        lighting->builtGlow = glow;
        lighting->tileset = gMapHeader.mapLayout->secondaryTileset;
        lighting->rebuild = TRUE;
    }

    for (i = 0; i < 3; i++)
    {
        u32 tint = TINT_ONE - (TINT_ONE - lighting->tint[i]) * (31 - whiteness) / 31;

        if (tint == lighting->built[i])
            continue;
        lighting->built[i] = tint;
        lighting->rebuild = TRUE;
        for (value = 0; value < 32; value++)
            lighting->channel[i][value] = ((value * tint + TINT_ONE / 2) / TINT_ONE) << (5 * i);
    }
}

// Turns glass into lamplight. The result follows the brightness of the color
// given, so a window darkens with the rest of the screen in a fade.
static void LightGlass(u16 *lit, const u16 *source, u32 colors, u32 glow)
{
    u32 i;

    for (i = 1; i < 16; i++)
    {
        u32 r, g, b, luma;

        if (!(colors & (1 << i)))
            continue;
        r = source[i] & 31;
        g = (source[i] >> 5) & 31;
        b = (source[i] >> 10) & 31;
        luma = (r + 2 * g + b) / 4;
        r = lit[i] & 31;
        g = (lit[i] >> 5) & 31;
        b = (lit[i] >> 10) & 31;
        r = (r * (GLOW_ONE - glow) + min(31, luma * 5 / 4) * glow) / GLOW_ONE;
        g = (g * (GLOW_ONE - glow) + luma * 9 / 8 * glow) / GLOW_ONE;
        b = (b * (GLOW_ONE - glow) + luma * 5 / 8 * glow) / GLOW_ONE;
        lit[i] = r | (g << 5) | (b << 10);
    }
}

// A bit for each palette that has to be tinted again.
static u32 GetChangedPalettes(const struct Lighting *lighting)
{
    u32 palette, i;
    u32 changed = 0;

    if (lighting->rebuild)
        return 0xFFFFFFFF;

    for (palette = 0; palette < PLTT_BUFFER_SIZE / 16; palette++)
    {
        const u32 *now = (const u32 *)&gPlttBufferFaded[PLTT_ID(palette)];
        const u32 *then = (const u32 *)&lighting->source[PLTT_ID(palette)];

        for (i = 0; i < 8 && now[i] == then[i]; i++)
            ;
        if (i != 8)
            changed |= 1u << palette;
    }
    return changed;
}

// Composes the other copy from the faded buffer, then makes it the complete
// one. VBlank may run anywhere in here.
static void Compose(struct Lighting *lighting)
{
    u32 palette, i, changed;
    u16 *next = lighting->lit[lighting->complete == lighting->lit[0]];

    BuildChannels(lighting);
    changed = GetChangedPalettes(lighting);
    if (changed == 0)
        return;

    for (palette = 0; palette < PLTT_BUFFER_SIZE / 16; palette++)
    {
        const u16 *faded = &gPlttBufferFaded[PLTT_ID(palette)];
        u16 *source = &lighting->source[PLTT_ID(palette)];
        u16 *lit = &next[PLTT_ID(palette)];

        if (!(changed & (1u << palette)))
        {
            if (lighting->behind & (1u << palette))
                CpuFastCopy(&lighting->complete[PLTT_ID(palette)], lit, PLTT_SIZE_4BPP);
            continue;
        }

        CpuFastCopy(faded, source, PLTT_SIZE_4BPP);
        if (palette >= NUM_LIT_BG_PALETTES && palette < 16)
        {
            CpuFastCopy(source, lit, PLTT_SIZE_4BPP);
            continue;
        }
        for (i = 0; i < 16; i++)
        {
            u32 color = source[i];

            lit[i] = lighting->channel[0][color & 31]
                   | lighting->channel[1][(color >> 5) & 31]
                   | lighting->channel[2][(color >> 10) & 31];
        }
        if (lighting->builtGlow != 0)
        {
            if (palette == WINDOW_PALETTE)
                LightGlass(lit, source, GLASS_COLORS, lighting->builtGlow);
            else if (palette == LAB_PALETTE && lighting->tileset == &gTileset_PalletTown)
                LightGlass(lit, source, LAB_GLASS_COLORS, lighting->builtGlow);
        }
    }
    lighting->rebuild = FALSE;
    lighting->behind = changed;
    asm("" ::: "memory"); // every color is written before VBlank can see the copy
    lighting->complete = next;
}

// Moves the shown tint one step towards the period's, unless a fade is running.
static void StepTint(struct Lighting *lighting, const u8 *target, u32 glow)
{
    u32 i;

    if (gPaletteFade.active || !IsWeatherNotFadingIn())
        return;
    if (++lighting->frames < FRAMES_PER_STEP)
        return;
    lighting->frames = 0;

    for (i = 0; i < 3; i++)
    {
        if (lighting->tint[i] < target[i])
            lighting->tint[i]++;
        else if (lighting->tint[i] > target[i])
            lighting->tint[i]--;
    }
    if (lighting->glow < glow)
        lighting->glow++;
    else if (lighting->glow > glow)
        lighting->glow--;
}

static u32 GetGlow(u32 period)
{
    return period == TIME_OF_DAY_NIGHT ? GLOW_ONE : 0;
}

static bool32 IsUntinted(const u8 *tint)
{
    return tint[0] == TINT_ONE && tint[1] == TINT_ONE && tint[2] == TINT_ONE;
}

void EarthBrownLighting_Update(void)
{
    const u8 *target;
    u32 period, i;
    bool32 arriving;

    if (!IsFieldShown())
    {
        sFieldShown = FALSE;
        Release();
        return;
    }

    // Coming onto the field (from a warp, menu, battle or Continue) shows the
    // period at once. A change while already there is blended in.
    arriving = !sFieldShown;
    sFieldShown = TRUE;
    period = EarthBrownClock_GetPeriod();
    target = sTints[period];

    if (sLighting == NULL)
    {
        if (IsUntinted(target))
            return;
        if (!HeapHasRoom(sizeof(struct Lighting)))
            return; // daylight
        sLighting = AllocZeroed(sizeof(struct Lighting));
        for (i = 0; i < 3; i++)
            sLighting->tint[i] = arriving ? target[i] : TINT_ONE;
        sLighting->glow = arriving ? GetGlow(period) : 0;
        sLighting->rebuild = TRUE;
    }
    else if (arriving)
    {
        for (i = 0; i < 3; i++)
            sLighting->tint[i] = target[i];
        sLighting->glow = GetGlow(period);
    }
    else
    {
        StepTint(sLighting, target, GetGlow(period));
    }

    // Only untinted periods have no glow.
    if (IsUntinted(sLighting->tint) && IsUntinted(target) && sLighting->glow == 0)
    {
        Release();
        return;
    }
    Compose(sLighting);
}

// Called at VBlank, so it must give a complete palette at any moment.
const u16 *EarthBrownLighting_GetPalette(void)
{
    if (sLighting == NULL || sLighting->complete == NULL || !IsFieldShown())
        return gPlttBufferFaded;
    return sLighting->complete;
}

const u16 *EarthBrownLighting_Recompose(void)
{
    if (sLighting != NULL && IsFieldShown())
        Compose(sLighting);
    return EarthBrownLighting_GetPalette();
}

// The metatile's tiles, with window glass moved to the window palette.
const u16 *EarthBrownLighting_GetMetatileTiles(const u16 *tiles, const struct MapLayout *layout, u16 *buffer)
{
    const struct WindowTiles *secondary = NULL;
    u32 i, j;

    if (!IsMapTypeOutdoors(gMapHeader.mapType) || layout->primaryTileset != &gTileset_General)
        return tiles;

    for (i = 0; i < ARRAY_COUNT(sSecondaryWindows); i++)
    {
        if (sSecondaryWindows[i].tileset == layout->secondaryTileset)
            secondary = &sSecondaryWindows[i];
    }

    for (i = 0; i < NUM_TILES_PER_METATILE; i++)
    {
        u32 tile = tiles[i] & 0x3FF;
        const u16 *list = sGeneralWindows;
        u32 count = ARRAY_COUNT(sGeneralWindows);

        buffer[i] = tiles[i];
        if ((tiles[i] >> 12) != GLASS_PALETTE)
            continue;
        if (tile >= NUM_TILES_IN_PRIMARY)
        {
            if (secondary == NULL)
                continue;
            list = secondary->tiles;
            count = secondary->count;
        }
        for (j = 0; j < count && list[j] <= tile; j++)
        {
            if (list[j] == tile)
                buffer[i] = (tiles[i] & 0x0FFF) | (WINDOW_PALETTE << 12);
        }
    }
    return buffer;
}

// Call after writing the tilesets' palettes to a palette buffer.
void EarthBrownLighting_CopyWindowPalette(u16 *palettes)
{
    if (IsMapTypeOutdoors(gMapHeader.mapType))
        CpuCopy16(&palettes[BG_PLTT_ID(GLASS_PALETTE)], &palettes[BG_PLTT_ID(WINDOW_PALETTE)], PLTT_SIZE_4BPP);
}

void EarthBrownLighting_OnHeapReset(void)
{
    sLighting = NULL;
}

#endif // EARTHBROWN
