#include "global.h"

#ifdef EARTHBROWN

#include "gflib.h"
#include "earthbrown_clock.h"
#include "help_system.h"
#include "menu.h"
#include "overworld.h"
#include "string_util.h"
#include "task.h"
#include "text_window.h"
#include "trig.h"
#include "constants/songs.h"

// The bedroom wall clock: view the time, or set it on the clock face. As in
// Ruby, Sapphire and Emerald, holding Left or Right turns the minute hand, ever
// faster, and A asks whether the time is right.

enum
{
    WIN_FACE,
    WIN_INFO,
    WIN_MSG,
};

#define STD_FRAME_TILE    0x001
#define STD_FRAME_PALETTE 15
#define FACE_PALETTE      14

#define FACE_SIZE   96
#define FACE_CENTER (FACE_SIZE / 2)
#define FACE_BYTES  (FACE_SIZE * FACE_SIZE / 2)

enum
{
    FACE_CLEAR,
    FACE_WHITE,
    FACE_DARK,
    FACE_GRAY,
    FACE_RIM,
    FACE_RED,
};

// Frames a direction is held before the minutes start to run.
#define HOLD_DELAY 20

struct WallClock
{
    bool8 cameFromView; // Cancel returns to the view rather than the room
    u8 hour;            // the time on the face
    u8 minute;
    u8 holdFrames;
    u8 degrees;         // minute hand movement not yet counted
    u32 shown;          // what the view last drew
    u16 tilemap[BG_SCREEN_SIZE / 2];
    u8 face[FACE_BYTES]; // the face without its hands
};

static EWRAM_DATA struct WallClock *sClock = NULL;

static void Task_ClockWaitFadeIn(u8 taskId);
static void Task_ClockView(u8 taskId);
static void Task_ClockSet(u8 taskId);
static void Task_ClockConfirm(u8 taskId);
static void Task_ClockFadeOut(u8 taskId);

static const struct BgTemplate sBgTemplates[] =
{
    {
        .bg = 0,
        .charBaseIndex = 0,
        .mapBaseIndex = 31,
    }
};

static const struct WindowTemplate sWindowTemplates[] =
{
    [WIN_FACE] = {
        .bg = 0,
        .tilemapLeft = 2,
        .tilemapTop = 1,
        .width = FACE_SIZE / 8,
        .height = FACE_SIZE / 8,
        .paletteNum = FACE_PALETTE,
        .baseBlock = 0x010
    },
    [WIN_INFO] = {
        .bg = 0,
        .tilemapLeft = 16,
        .tilemapTop = 2,
        .width = 12,
        .height = 8,
        .paletteNum = STD_FRAME_PALETTE,
        .baseBlock = 0x0A0
    },
    [WIN_MSG] = {
        .bg = 0,
        .tilemapLeft = 2,
        .tilemapTop = 15,
        .width = 26,
        .height = 4,
        .paletteNum = STD_FRAME_PALETTE,
        .baseBlock = 0x100
    },
    DUMMY_WIN_TEMPLATE
};

static const struct WindowTemplate sYesNoTemplate =
{
    .bg = 0,
    .tilemapLeft = 21,
    .tilemapTop = 9,
    .width = 6,
    .height = 4,
    .paletteNum = STD_FRAME_PALETTE,
    .baseBlock = 0x168
};

static const u16 sFacePalette[16] =
{
    [FACE_WHITE] = RGB(31, 31, 31),
    [FACE_DARK] = RGB(8, 8, 12),
    [FACE_GRAY] = RGB(20, 20, 21),
    [FACE_RIM] = RGB(28, 17, 10),
    [FACE_RED] = RGB(26, 7, 6),
};

static const u16 sBackdropColor[] = {RGB(9, 14, 18)};

static const u8 sTextColor[] = {TEXT_COLOR_WHITE, TEXT_COLOR_DARK_GRAY, TEXT_COLOR_LIGHT_GRAY};

static const u8 sText_Clock[] = _("WALL CLOCK");
static const u8 sText_SetTime[] = _("SET THE TIME");
static const u8 sText_AM[] = _(" AM");
static const u8 sText_PM[] = _(" PM");
static const u8 sText_Colon[] = _(":");
static const u8 sText_Morning[] = _("MORNING");
static const u8 sText_Day[] = _("DAY");
static const u8 sText_Evening[] = _("EVENING");
static const u8 sText_Night[] = _("NIGHT");
static const u8 sText_CartridgeClock[] = _("CARTRIDGE CLOCK");
static const u8 sText_GameClock[] = _("GAME CLOCK");
static const u8 sText_ViewKeys[] = _("{A_BUTTON}ADJUST   {B_BUTTON}EXIT");
static const u8 sText_CheckTime[] = _("Please check the time.");
static const u8 sText_PlayOnly[] = _("Time passes only while you play.");
static const u8 sText_SetKeys[] = _("{DPAD_LEFTRIGHT}MINUTE   {DPAD_UPDOWN}HOUR");
static const u8 sText_ConfirmKeys[] = _("{A_BUTTON}OK   {B_BUTTON}CANCEL");
static const u8 sText_IsThisCorrect[] = _("Is this the correct time?");

static const u8 *const sPeriodNames[] =
{
    [TIME_OF_DAY_MORNING] = sText_Morning,
    [TIME_OF_DAY_DAY] = sText_Day,
    [TIME_OF_DAY_EVENING] = sText_Evening,
    [TIME_OF_DAY_NIGHT] = sText_Night,
};

static void FillDisc(s32 radius, u32 color)
{
    s32 y, x;

    for (y = -radius; y <= radius; y++)
    {
        x = Sqrt(radius * radius - y * y);
        FillWindowPixelRect(WIN_FACE, PIXEL_FILL(color), FACE_CENTER - x, FACE_CENTER + y, 2 * x + 1, 1);
    }
}

// A line out from the center. 0 degrees is twelve o'clock.
static void DrawSpoke(u32 degrees, s32 from, s32 to, u32 size, u32 color)
{
    s32 sin = Sin2(degrees);
    s32 cos = Cos2(degrees);
    s32 r, x, y;

    for (r = from; r <= to; r++)
    {
        x = FACE_CENTER + ((sin * r + 0x800) >> 12) - size / 2;
        y = FACE_CENTER - ((cos * r + 0x800) >> 12) - size / 2;
        FillWindowPixelRect(WIN_FACE, PIXEL_FILL(color), x, y, size, size);
    }
}

static void *FaceTiles(void)
{
    return (void *)GetWindowAttribute(WIN_FACE, WINDOW_TILE_DATA);
}

static void BuildFace(void)
{
    u32 i;

    FillWindowPixelBuffer(WIN_FACE, PIXEL_FILL(FACE_CLEAR));
    FillDisc(47, FACE_DARK);
    FillDisc(45, FACE_RIM);
    FillDisc(40, FACE_DARK);
    FillDisc(39, FACE_WHITE);
    for (i = 0; i < 12; i++)
    {
        if (i % 3 == 0)
            DrawSpoke(i * 30, 31, 37, 3, FACE_DARK);
        else
            DrawSpoke(i * 30, 34, 37, 2, FACE_GRAY);
    }
    CpuCopy32(FaceTiles(), sClock->face, FACE_BYTES);
}

static void DrawHands(void)
{
    CpuCopy32(sClock->face, FaceTiles(), FACE_BYTES);
    DrawSpoke((sClock->hour % 12) * 30 + sClock->minute / 2, 0, 21, 4, FACE_DARK);
    DrawSpoke(sClock->minute * 6, 0, 33, 2, FACE_RED);
    FillDisc(3, FACE_DARK);
    CopyWindowToVram(WIN_FACE, COPYWIN_GFX);
}

static void PrintCentered(u32 fontId, const u8 *text, u32 y)
{
    s32 x = (sWindowTemplates[WIN_INFO].width * 8 - GetStringWidth(fontId, text, 0)) / 2;

    AddTextPrinterParameterized3(WIN_INFO, fontId, x, y, sTextColor, TEXT_SKIP_DRAW, text);
}

static void DrawInfo(bool32 isView)
{
    u8 text[16];
    u8 *end;
    u32 hour = sClock->hour % 12;

    DrawStdFrameWithCustomTileAndPalette(WIN_INFO, FALSE, STD_FRAME_TILE, STD_FRAME_PALETTE);
    PrintCentered(FONT_NORMAL, isView ? sText_Clock : sText_SetTime, 1);

    end = ConvertIntToDecimalStringN(text, hour ? hour : 12, STR_CONV_MODE_LEFT_ALIGN, 2);
    end = StringCopy(end, sText_Colon);
    end = ConvertIntToDecimalStringN(end, sClock->minute, STR_CONV_MODE_LEADING_ZEROS, 2);
    StringCopy(end, sClock->hour < 12 ? sText_AM : sText_PM);
    PrintCentered(FONT_NORMAL, text, 18);

    PrintCentered(FONT_NORMAL, sPeriodNames[EarthBrownClock_GetPeriodForHour(sClock->hour)], 33);
    if (isView)
        PrintCentered(FONT_SMALL, EarthBrownClock_IsUsingRtc() ? sText_CartridgeClock : sText_GameClock, 50);
    CopyWindowToVram(WIN_INFO, COPYWIN_FULL);
}

static void DrawMessage(const u8 *first, const u8 *second)
{
    DrawStdFrameWithCustomTileAndPalette(WIN_MSG, FALSE, STD_FRAME_TILE, STD_FRAME_PALETTE);
    AddTextPrinterParameterized3(WIN_MSG, FONT_NORMAL, 4, 1, sTextColor, TEXT_SKIP_DRAW, first);
    if (second != NULL)
        AddTextPrinterParameterized3(WIN_MSG, FONT_NORMAL, 4, 16, sTextColor, TEXT_SKIP_DRAW, second);
    CopyWindowToVram(WIN_MSG, COPYWIN_FULL);
}

// Everything the view shows, so it is redrawn only when that changes.
static u32 ViewState(const struct ClockTime *time)
{
    return (time->hour * 60 + time->minute) * 4
         + (EarthBrownClock_IsUsingRtc() ? 2 : 0)
         + (EarthBrownClock_NeedsCheck() ? 1 : 0);
}

static void UpdateView(bool32 redraw)
{
    struct ClockTime time;
    const u8 *note = NULL;
    u32 state;

    EarthBrownClock_GetTime(&time);
    state = ViewState(&time);
    if (!redraw && state == sClock->shown)
        return;

    sClock->shown = state;
    sClock->hour = time.hour;
    sClock->minute = time.minute;
    if (EarthBrownClock_NeedsCheck())
        note = sText_CheckTime;
    else if (!EarthBrownClock_IsUsingRtc())
        note = sText_PlayOnly;
    DrawHands();
    DrawInfo(TRUE);
    DrawMessage(sText_ViewKeys, note);
}

static void DrawSetScreen(void)
{
    DrawHands();
    DrawInfo(FALSE);
    DrawMessage(sText_SetKeys, sText_ConfirmKeys);
}

// From the room with no time set, or from the view to adjust it.
static void StartSetting(bool32 cameFromView)
{
    struct ClockTime time;

    if (!EarthBrownClock_GetTime(&time))
        time.hour = 10; // Emerald's starting time
    sClock->cameFromView = cameFromView;
    sClock->hour = time.hour;
    sClock->minute = time.minute;
    sClock->holdFrames = 0;
    sClock->degrees = 0;
    DrawSetScreen();
}

static void StepMinute(s32 direction)
{
    s32 minutes = sClock->hour * 60 + sClock->minute + direction;

    minutes = (minutes + 24 * 60) % (24 * 60);
    sClock->hour = minutes / 60;
    sClock->minute = minutes % 60;
}

static bool32 MoveHands(void)
{
    s32 direction = 0;
    u32 speed;

    if (JOY_REPT(DPAD_UP))
    {
        sClock->hour = (sClock->hour + 1) % 24;
        return TRUE;
    }
    if (JOY_REPT(DPAD_DOWN))
    {
        sClock->hour = (sClock->hour + 23) % 24;
        return TRUE;
    }

    if (JOY_HELD(DPAD_LEFT))
        direction = -1;
    else if (JOY_HELD(DPAD_RIGHT))
        direction = 1;

    if (direction == 0)
    {
        sClock->holdFrames = 0;
        sClock->degrees = 0;
        return FALSE;
    }

    if (JOY_NEW(DPAD_LEFT | DPAD_RIGHT))
    {
        sClock->holdFrames = 0;
        sClock->degrees = 0;
        StepMinute(direction);
        return TRUE;
    }

    if (sClock->holdFrames < 0xFF)
        sClock->holdFrames++;
    if (sClock->holdFrames <= HOLD_DELAY)
        return FALSE;

    // Emerald's acceleration, up to one minute a frame.
    speed = sClock->holdFrames - HOLD_DELAY;
    sClock->degrees += speed > 60 ? 6 : speed > 30 ? 3 : speed > 10 ? 2 : 1;
    if (sClock->degrees < 6)
        return FALSE;
    sClock->degrees -= 6;
    StepMinute(direction);
    return TRUE;
}

static void VBlankCB_WallClock(void)
{
    LoadOam();
    ProcessSpriteCopyRequests();
    TransferPlttBuffer();
}

static void CB2_WallClock(void)
{
    RunTasks();
    AnimateSprites();
    BuildOamBuffer();
    UpdatePaletteFade();
}

static void CB2_InitWallClock(void)
{
    struct ClockTime time;

    SetVBlankCallback(NULL);
    SetGpuReg(REG_OFFSET_DISPCNT, 0);
    SetGpuReg(REG_OFFSET_BLDCNT, 0);
    SetGpuReg(REG_OFFSET_BLDALPHA, 0);
    SetGpuReg(REG_OFFSET_BLDY, 0);
    DmaClearLarge16(3, (void *)VRAM, VRAM_SIZE, 0x1000);
    DmaClear32(3, (void *)OAM, OAM_SIZE);
    DmaClear16(3, (void *)PLTT, PLTT_SIZE);
    ResetPaletteFade();
    ResetSpriteData();
    ResetTasks();
    HelpSystem_Disable();

    sClock = AllocZeroed(sizeof(*sClock));
    ResetBgsAndClearDma3BusyFlags(FALSE);
    InitBgsFromTemplates(0, sBgTemplates, ARRAY_COUNT(sBgTemplates));
    SetBgTilemapBuffer(0, sClock->tilemap);
    ChangeBgX(0, 0, 0);
    ChangeBgY(0, 0, 0);
    InitWindows(sWindowTemplates);
    DeactivateAllTextPrinters();

    LoadStdWindowGfx(WIN_MSG, STD_FRAME_TILE, BG_PLTT_ID(STD_FRAME_PALETTE));
    LoadPalette(sFacePalette, BG_PLTT_ID(FACE_PALETTE), sizeof(sFacePalette));
    LoadPalette(sBackdropColor, BG_PLTT_ID(0), sizeof(sBackdropColor));
    PutWindowTilemap(WIN_FACE);
    BuildFace();

    EarthBrownClock_Refresh();
    if (EarthBrownClock_GetTime(&time))
        UpdateView(TRUE);
    else
        StartSetting(FALSE);

    CopyBgTilemapBufferToVram(0);
    SetGpuReg(REG_OFFSET_DISPCNT, DISPCNT_MODE_0 | DISPCNT_OBJ_1D_MAP | DISPCNT_OBJ_ON);
    ShowBg(0);
    BeginNormalPaletteFade(PALETTES_ALL, 0, 16, 0, RGB_BLACK);
    SetVBlankCallback(VBlankCB_WallClock);
    CreateTask(Task_ClockWaitFadeIn, 0);
    SetMainCallback2(CB2_WallClock);
}

static void Task_ClockWaitFadeIn(u8 taskId)
{
    if (!gPaletteFade.active)
        gTasks[taskId].func = EarthBrownClock_IsSet() ? Task_ClockView : Task_ClockSet;
}

static void Close(u8 taskId)
{
    BeginNormalPaletteFade(PALETTES_ALL, 0, 0, 16, RGB_BLACK);
    gTasks[taskId].func = Task_ClockFadeOut;
}

static void Task_ClockView(u8 taskId)
{
    UpdateView(FALSE);
    if (JOY_NEW(A_BUTTON))
    {
        PlaySE(SE_SELECT);
        StartSetting(TRUE);
        gTasks[taskId].func = Task_ClockSet;
    }
    else if (JOY_NEW(B_BUTTON))
    {
        PlaySE(SE_SELECT);
        Close(taskId);
    }
}

static void Task_ClockSet(u8 taskId)
{
    if (JOY_NEW(A_BUTTON))
    {
        PlaySE(SE_SELECT);
        DrawMessage(sText_IsThisCorrect, NULL);
        CreateYesNoMenu(&sYesNoTemplate, FONT_NORMAL, 0, 2, STD_FRAME_TILE, STD_FRAME_PALETTE, 0);
        CopyBgTilemapBufferToVram(0);
        gTasks[taskId].func = Task_ClockConfirm;
    }
    else if (JOY_NEW(B_BUTTON))
    {
        PlaySE(SE_SELECT);
        if (sClock->cameFromView)
        {
            UpdateView(TRUE);
            gTasks[taskId].func = Task_ClockView;
        }
        else
        {
            Close(taskId);
        }
    }
    else if (MoveHands())
    {
        DrawHands();
        DrawInfo(FALSE);
    }
}

static void Task_ClockConfirm(u8 taskId)
{
    switch (Menu_ProcessInputNoWrapClearOnChoose())
    {
    case 0: // Yes
        PlaySE(SE_SELECT);
        EarthBrownClock_SetTime(sClock->hour, sClock->minute);
        CopyBgTilemapBufferToVram(0);
        Close(taskId);
        break;
    case 1: // No
    case MENU_B_PRESSED:
        PlaySE(SE_SELECT);
        // The menu covered part of the info window.
        DrawSetScreen();
        CopyBgTilemapBufferToVram(0);
        gTasks[taskId].func = Task_ClockSet;
        break;
    }
}

static void Task_ClockFadeOut(u8 taskId)
{
    if (!gPaletteFade.active)
    {
        DestroyTask(taskId);
        FreeAllWindowBuffers();
        FREE_AND_SET_NULL(sClock);
        HelpSystem_Enable();
        SetMainCallback2(gMain.savedCallback);
    }
}

// Script special. The script fades out first and waits.
void EarthBrown_ShowWallClock(void)
{
    CleanupOverworldWindowsAndTilemaps();
    gMain.savedCallback = CB2_ReturnToFieldContinueScript;
    SetMainCallback2(CB2_InitWallClock);
}

// Script special.
u16 EarthBrown_IsClockSet(void)
{
    return EarthBrownClock_IsSet();
}

#endif // EARTHBROWN
