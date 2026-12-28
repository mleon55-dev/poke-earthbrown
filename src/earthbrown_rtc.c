#include "global.h"

#ifdef EARTHBROWN

#include "earthbrown_rtc.h"

// The GPIO protocol follows pret/pokeemerald src/siirtc.c. Two differences:
// the port is only readable during a transaction, so the ROM bytes under it
// read as usual the rest of the time, and nothing here writes the chip unless
// it reports that it has lost its time.

#define GPIO_PORT_DATA        (*(vu16 *)0x80000C4)
#define GPIO_PORT_DIRECTION   (*(vu16 *)0x80000C6)
#define GPIO_PORT_READ_ENABLE (*(vu16 *)0x80000C8)

#define SCK_HI 1
#define SIO_HI 2
#define CS_HI  4

#define DIR_ALL_OUT 7
#define DIR_SIO_IN  5

#define CMD(n)       (0x60 | ((n) << 1))
#define CMD_RESET    CMD(0)
#define CMD_STATUS   CMD(1)
#define CMD_DATETIME CMD(2)
#define CMD_READ     1

#define STATUS_24HOUR 0x40
#define STATUS_POWER  0x80 // the chip lost power since its last reset
#define SECOND_TEST_MODE 0x80
#define HOUR_PM 0x80

#define DATETIME_LENGTH 7

static void SendByte(u32 value)
{
    u32 i;
    u32 bit;

    for (i = 0; i < 8; i++)
    {
        bit = ((value >> i) & 1) * SIO_HI;
        GPIO_PORT_DATA = bit | CS_HI;
        GPIO_PORT_DATA = bit | CS_HI;
        GPIO_PORT_DATA = bit | CS_HI;
        GPIO_PORT_DATA = bit | SCK_HI | CS_HI;
    }
}

// Commands go out most significant bit first, data least significant first.
static void SendCommand(u32 command)
{
    u32 i;
    u32 reversed = 0;

    for (i = 0; i < 8; i++)
        reversed |= ((command >> i) & 1) << (7 - i);
    SendByte(reversed);
}

static u8 ReceiveByte(void)
{
    u32 i;
    u32 value = 0;

    for (i = 0; i < 8; i++)
    {
        GPIO_PORT_DATA = CS_HI;
        GPIO_PORT_DATA = CS_HI;
        GPIO_PORT_DATA = CS_HI;
        GPIO_PORT_DATA = CS_HI;
        GPIO_PORT_DATA = CS_HI;
        GPIO_PORT_DATA = SCK_HI | CS_HI;
        value = (value >> 1) | (((GPIO_PORT_DATA & SIO_HI) >> 1) << 7);
    }
    return value;
}

static void Select(u32 command)
{
    GPIO_PORT_DATA = SCK_HI;
    GPIO_PORT_DATA = SCK_HI | CS_HI;
    GPIO_PORT_DIRECTION = DIR_ALL_OUT;
    SendCommand(command);
    if (command & CMD_READ)
        GPIO_PORT_DIRECTION = DIR_SIO_IN;
}

static void Deselect(void)
{
    GPIO_PORT_DATA = SCK_HI;
    GPIO_PORT_DATA = SCK_HI;
}

void EarthBrownRtc_Read(struct EarthBrownRtcRaw *raw)
{
    u8 *bytes = (u8 *)raw;
    u32 i;
    u16 ime = REG_IME;

    REG_IME = 0;
    GPIO_PORT_READ_ENABLE = 1;

    Select(CMD_STATUS | CMD_READ);
    raw->status = ReceiveByte();
    Deselect();

    Select(CMD_DATETIME | CMD_READ);
    for (i = 0; i < DATETIME_LENGTH; i++)
        bytes[i] = ReceiveByte();
    Deselect();
    raw->hour &= ~HOUR_PM;

    GPIO_PORT_READ_ENABLE = 0;
    REG_IME = ime;
}

// Resets the chip to 2000-01-01 00:00 and puts it in 24-hour mode.
void EarthBrownRtc_Init(void)
{
    u16 ime = REG_IME;

    REG_IME = 0;

    Select(CMD_RESET);
    Deselect();

    Select(CMD_STATUS);
    SendByte(STATUS_24HOUR);
    Deselect();

    REG_IME = ime;
}

// A chip in one of these states holds no usable time until it is reset.
bool32 EarthBrownRtc_NeedsInit(const struct EarthBrownRtcRaw *raw)
{
    return (raw->status & STATUS_POWER)
        || !(raw->status & STATUS_24HOUR)
        || (raw->second & SECOND_TEST_MODE);
}

// -1 if the byte is not two decimal digits.
static s32 FromBcd(u8 value)
{
    if ((value >> 4) > 9 || (value & 0xF) > 9)
        return -1;
    return (value >> 4) * 10 + (value & 0xF);
}

// Seconds since 2000-01-01 00:00. FALSE if there is no chip, or if it has lost
// its time or returned something that is not a date.
bool32 EarthBrownRtc_Decode(const struct EarthBrownRtcRaw *raw, u32 *seconds)
{
    static const u8 sDaysInMonth[] = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
    s32 year, month, day, hour, minute, second;
    s32 i, length;
    u32 days;

    if (EarthBrownRtc_NeedsInit(raw))
        return FALSE;

    year = FromBcd(raw->year);
    month = FromBcd(raw->month);
    day = FromBcd(raw->day);
    hour = FromBcd(raw->hour);
    minute = FromBcd(raw->minute);
    second = FromBcd(raw->second);
    if (year < 0 || month < 1 || month > 12 || day < 1
     || hour < 0 || hour > 23 || minute < 0 || minute > 59 || second < 0 || second > 59)
        return FALSE;

    // Every fourth year from 2000 to 2099 is a leap year.
    length = sDaysInMonth[month - 1] + (month == 2 && (year % 4) == 0);
    if (day > length)
        return FALSE;

    days = year * 365 + (year + 3) / 4 + day - 1;
    for (i = 1; i < month; i++)
        days += sDaysInMonth[i - 1];
    if (month > 2 && (year % 4) == 0)
        days++;

    *seconds = ((days * 24 + hour) * 60 + minute) * 60 + second;
    return TRUE;
}

#endif // EARTHBROWN
