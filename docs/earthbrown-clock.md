# EarthBrown in-game clock

The clock foundation: setting, viewing and adjusting the time, keeping it across saves, and reading it from game code. EarthBrown builds only. Outdoor [lighting](earthbrown-roadmap.md#additional-feature-checklist) follows its period, and [Eevee's evolutions](#eevees-evolutions) use it; encounters and night events do not yet.

## Using the clock

The wall clock is in the player's bedroom in Pallet Town, on the wall left of the stairs. Face it from below and press A.

- **Not set.** The game says the hands have not been set and asks whether to set them. Saying no, or pressing B on the clock face, leaves the clock unset. A new game starts this way, and nothing forces setup.
- **Setting.** The face starts at 10:00. Left and Right move the minute hand (holding speeds it up), Up and Down change the hour, A asks for confirmation and B cancels.
- **Set.** The screen shows the time, the period and the source: `CARTRIDGE CLOCK` or `GAME CLOCK`. A adjusts and B leaves. Cancelling an adjustment keeps the previous time.

A save from before this feature has no clock data, so it is offered setup the first time the player uses the clock.

A confirmed time is written by the next in-game save. Resetting without saving discards it.

## Reading the time from game code

[`earthbrown_clock.h`](../include/earthbrown_clock.h) is the shared interface. The getters read the save block only and never touch the cartridge.

| Call | Before setup | After setup |
| --- | --- | --- |
| `EarthBrownClock_IsSet()` | `FALSE` | `TRUE` |
| `EarthBrownClock_GetTime(&time)` | returns `FALSE`, all fields zero | `day`, `hour`, `minute`, `second` |
| `EarthBrownClock_GetPeriod()` | `TIME_OF_DAY_UNSET` (0) | `TIME_OF_DAY_MORNING`, `DAY`, `EVENING` or `NIGHT` |

Callers must handle `TIME_OF_DAY_UNSET`. Scripts have no getter yet.

| Period | Hours |
| --- | --- |
| Morning | 05:00 to 08:59 |
| Day | 09:00 to 16:59 |
| Evening | 17:00 to 19:59 |
| Night | 20:00 to 04:59 |

`day` counts midnights since the clock was first set. It is not a calendar date. An adjustment keeps the day number and sets the seconds to zero, so the time can move backwards. Future daily events need to tolerate that and large forward jumps.

## Eevee's evolutions

An Eevee with at least 220 friendship evolves when it levels up:

| Time | Evolves into |
| --- | --- |
| 05:00 to 19:59 (morning, day and evening) | Espeon |
| 20:00 to 04:59 (night) | Umbreon |
| Clock not set | Nothing; it stays Eevee |

- Battle EXP and Rare Candy both count, indoors and outdoors. The time used is the time when the game checks for evolution: after the battle, or after the Rare Candy's messages.
- Friendship is read at that check, after any rise from the level-up itself.
- Both clock sources work, the cartridge RTC and the frame counter.
- B cancels as usual, and a later level-up tries again.
- **National Pokédex.** FireRed stops any evolution into a species past Mew until the player has it, and EarthBrown keeps that rule. Before then the Eevee starts to evolve and stops by itself, as Golbat does.
- An Everstone prevents it, as for other level-up evolutions.

These are the only evolutions in the table that depend on the time. The check calls `EarthBrownClock_GetPeriod`, which reads the save block and does not touch the cartridge, so the [link rules](#link-activity) are unaffected. Stock FireRed builds keep both evolutions disabled. Trading does not evolve Eevee. Emerald's handler is the same check with other hours: day from 12:00 and night from 00:00. [Evolution check](../src/pokemon.c)

## Clock source and faults

With a working cartridge RTC the time is `RTC + saved offset`, so it advances while the console is off. Adjusting changes the offset and leaves the chip alone. Without one, the game counts frames: time passes only while playing, and Continue resumes from the saved time.

The game reads the chip on Continue, when the clock screen opens and about every half second of play.

| Situation | What the game does | What the clock screen shows |
| --- | --- | --- |
| Good reading, later than the last one | Time is reading plus offset | `CARTRIDGE CLOCK` |
| No chip, or an unusable reading: not a valid date, lost power, 12-hour mode or test mode | Counts frames from the time already shown | `GAME CLOCK`. "Please check the time." if the clock had been on the RTC, otherwise "Time passes only while you play." |
| Good reading again, and offset time has caught up with the time shown | Follows the saved offset again, so the outage and any time switched off are counted. A chip one second short is treated the same way, with a new offset | `CARTRIDGE CLOCK` |
| Good reading again, later than the last one, but offset time is behind the time shown (the chip ran slow or stood still) | Keeps the time shown and takes a new offset | `CARTRIDGE CLOCK`, "Please check the time." |
| Reading earlier than the last one (chip reset or replaced) | Keeps the time shown and takes a new offset | `CARTRIDGE CLOCK`, "Please check the time." |
| Same reading for 3,600 frames (about a minute) | Adds that minute, drops the offset and counts frames. When the chip runs again it takes a new offset | `GAME CLOCK`, "Please check the time." |
| Chip has lost its time and the player confirms a time | Resets the chip to 2000-01-01 in 24-hour mode, then offsets from it | `CARTRIDGE CLOCK` |

### When the chip comes back

While the game counts frames it keeps the last good reading and the offset. On the next good reading it compares two spans: the time the game has counted since that reading, and the time the chip says has passed. If the chip's span is at least as long, the offset is still right and is followed, which also picks up time spent switched off. If it is shorter, following the offset would move the clock backwards, so the game keeps its own time and sets the offset from the new reading. Later readings then run forward from there. The same rule applies on Continue and after a link.

Confirming a time on the clock screen always clears "Please check the time." The only chip write is that last recovery, and it takes effect whether or not the player then saves.

Limits:

- A chip moved **forward** by other software looks the same as time passing. The player can correct it by adjusting.
- A chip that stopped while the console was off is noticed about a minute into play.
- Time lost to a reset or replaced chip cannot be recovered.
- On the frame counter, time played after the last save is lost with the rest of the unsaved progress.
- Around a link, frames are counted and the chip is not read (below).

### Link activity

An RTC transaction turns interrupts off, so the game makes none from the opening of a link until two seconds after it closes. The clock keeps counting frames. This covers waiting for a partner, the session itself, cancelling and disconnecting, on the cable and the wireless adapter.

| Link | Starts | Ends |
| --- | --- | --- |
| Cable | `OpenLink` | `CloseLink`, which cancellation and link errors also call |
| Wireless | `OpenLink` | `CloseLink`, `LinkRfu_Shutdown`, a parent's shutdown after disconnecting, or a child leaving outside the Union Room |

`IsLinkSessionOpen` and the remote-players flag determine whether a link is active. The two-second delay covers adapter shutdown and sessions that close and reopen, as they do going into a link battle. When a wireless error closes the link, RTC polling can resume after the same delay while the error screen is still open. [Link code](../src/link.c)

If a time is confirmed while the port is off limits, it is kept on frames and the chip takes a new offset afterwards. A chip that needs recovery is not reset until a time is confirmed outside a link.

## Saved data

16 bytes at `SaveBlock2` offset `0x098`, inside the normal checksummed payload of both rotating slots. FireRed declares `localTimeOffset` and `lastBerryTreeUpdate` there and never uses them. No size or later offset changes.

| Offset | Field | Meaning |
| --- | --- | --- |
| `0x098` | `u16 signature` | `0x4B43` once set; also the layout version. Anything else means unset. |
| `0x09A` | `u16 flags` | 1: offset valid. 2: last reading was good. 4: ask the player to check. |
| `0x09C` | `u32 localSeconds` | Seconds since midnight of the day the clock was first set |
| `0x0A0` | `u32 rtcOffset` | `localSeconds - RTC seconds`, modulo 2^32 |
| `0x0A4` | `u32 rtcLastSeconds` | Last good reading, seconds since 2000-01-01 |

New Game zeroes the record. Older saves already hold zeroes there, so they need no migration.

Stock FireRed neither reads nor writes these bytes, and its New Game does not clear `SaveBlock2`. A New Game started on stock FireRed over an EarthBrown save may therefore carry the old clock record back to EarthBrown; the player can adjust it. This has not been run.

## Implementation notes

The reference is [pret/pokeemerald at `d2e25d26edb99e4341377c8c42af1c41e452a635`](https://github.com/pret/pokeemerald/tree/d2e25d26edb99e4341377c8c42af1c41e452a635): `src/rtc.c`, `src/siirtc.c`, `src/wallclock.c` and `data/scripts/players_house.inc`.

Emerald checks `FLAG_SET_WALL_CLOCK` to choose between the set and view screens, starts the set screen at 10:00 and asks "Is this the correct time?". Confirming stores `RTC - chosen time` in `SaveBlock2.localTimeOffset`, and local time is `RTC - offset`.

EarthBrown differs as follows:

- The record's signature marks the clock as set; no event flag is used.
- The current time and last reading are saved as well as the offset, for the software fallback and fault checks.
- The offset is stored with the opposite sign: time is `RTC + offset`.
- The player can adjust the time later.
- The chip is reset only when the player confirms a time. Emerald can reset it at boot.
- The GPIO port is readable only during a transaction.
- The clock face, bedroom clock tiles and screen are new EarthBrown art and code.

Code: [RTC driver](../src/earthbrown_rtc.c), [clock logic](../src/earthbrown_clock.c), [screen](../src/earthbrown_wall_clock.c), [bedroom script](../data/maps/PalletTown_PlayersHouse_2F/scripts.inc).

The bedroom clock uses EarthBrown copies of the `GenericBuilding1` tileset files. Changes to the stock tileset files need copying into them.

## Testing

`python tests/clock/run.py --prechange <EarthBrown built before the clock>` drives the clock in mGBA. See the [test script](../tests/clock/run.py) for the jobs.

**Results (2026-12-28).** All 31 jobs (525 checks) passed in mGBA 0.11.0, using both rotating slots, and `make compare_firered_rev1` matched. A new game, walking to the clock, the conversations, the clock screen, Continue and saving used button input. Older saves came from stock FireRed 1.1 and from EarthBrown built at commit `cd3b36ecc`.

| Case | How it was produced |
| --- | --- |
| RTC time across a power cycle | mGBA's own RTC through the real GPIO driver, two processes 75 seconds apart; also the virtual RTC |
| No usable RTC | A ROM copy with its Game Freak header name changed, so mGBA supplies no RTC |
| Invalid, stopped, reset, lost-power and vanishing chip | Virtual RTC: a breakpoint rewrites the bytes the game read before it decodes them |
| Time-of-day boundaries | The saved time written to memory, read back through `EarthBrownClock_GetPeriod` |
| Remote-players flag alone | The flag set by memory write, with no link open. This shows only that the port is not read and time is counted |
| Cable setup, waiting and cancelling | The Colosseum attendant's script, started from the bedroom: it saves, calls `TryBattleLinkup` and waits with the serial port and its interrupt on. B cancels through the script's own `CloseLink` |
| Cable disconnect | The same wait, then a connected state and checksum error written to `gLink`. The game's own error handling closes the link and shows the error screen. The clock screen's refresh and time confirmation are also called during the wait |
| Wireless setup and stop | The wireless status screen's listen task: `OpenLink`, the RFU link manager, then `LinkRfu_Shutdown`. mGBA has no wireless adapter, so this covers the guard between those calls, not radio traffic |
| Wireless error screen | A separate mGBA test injected an RFU error. The game's error handler closed the link, and the first RTC read came 148 frames later while the error screen was still open. Physical adapter behavior remains unverified. |
| Chip back behind, ahead or one second short | Virtual RTC, with every frame checked for the time moving backwards |

The tests also warp the player into the bedroom where needed. Midnight rollover was checked on both the RTC and the frame counter.

Both fixes were run against the build from just before them (SHA-1 `1f4d85e5328e`). Times are local, `hh:mm:ss`; reads are RTC transactions.

| Case | Before | After |
| --- | --- | --- |
| Chip back one second ahead of its last reading, after about 30 seconds counted | 23:52:19 fell to 23:51:52 | 23:52:19, then 23:52:21 and on to 23:52:31 |
| The same on Continue | saved 23:52:29, loaded 23:51:51 | saved and loaded 23:52:29, then 23:52:38 |
| Chip back one second short of the count | 23:52:00 fell to 23:51:59 | stayed at 23:52:00 |
| Control: chip back ahead of the time shown | 23:52:19 to 23:53:31, old offset | the same |
| Cable, 10 seconds waiting for a partner | 22 reads | 0 reads, 23:52:06 to 23:52:16 |
| Wireless, 10 seconds of setup | 19 reads | 0 reads, 23:51:50 to 23:52:00 |

After a link closed, the first read came 123 frames later on the cable and 148 on wireless.

The only change to an earlier check is a longer wait after clearing the remote-players flag, to get past the two seconds.

### Eevee's evolutions

`python tests/eeveeevo/run.py --prechange <EarthBrown built before the evolutions>` levels Eevee up in mGBA. See the [test script](../tests/eeveeevo/eevee_test.lua).

**Results (2026-12-28).** All 19 jobs (586 checks) passed in mGBA 0.11.0. The clock suite above (31 jobs, 525 checks) and `tests/lighting` (13 jobs, 396 checks) passed on the same build, and `make compare_firered` and `make compare_firered_rev1` matched.

| Case | Result |
| --- | --- |
| 04:59:59, 05:00:00 | Umbreon, Espeon |
| 19:59:59, 20:00:00 | Espeon, Umbreon |
| 23:59:59, 00:00:00 | Umbreon, Umbreon |
| Friendship 219, 220 at the check | stays Eevee, evolves; by day and by night |
| Clock not set | stays Eevee; Rare Candy and battle, indoors and outdoors |
| Virtual RTC, frame counter | each gives Espeon and Umbreon, with the time set at the bedroom clock |
| Play across 20:00 and 05:00 | Espeon before 20:00, then Umbreon; Espeon after 05:00 |
| Save and Continue, frame counter | restored 19:30 gives Espeon, restored 04:30 gives Umbreon |
| Save and Continue, virtual RTC 20 minutes on | saved 19:50 gives Umbreon, saved 04:50 gives Espeon |
| B during the scene | stays Eevee, then evolves at the next level; Rare Candy and battle |
| No National Pokédex | the scene starts and stops; stays Eevee |
| Stock FireRed 1.1, EarthBrown before the change | stays Eevee, by day and by night |

Rare Candy came from the Bag and the battles, against a wild Magikarp, were fought with button input. The fixtures:

- Eevee were given by script at level 20, then had friendship, EXP (one short of the next level) and a met location of 0 written to memory. The National Pokédex, the party-menu flag and the Rare Candy were also set by script, and the outdoor cases warped to Pallet Town.
- For the boundary, friendship, cancellation, National Pokédex and `battles` jobs, the saved time was written to memory as the evolution check was entered. The other clock cases wrote no time.
- The stock and pre-change controls had a clock record written into `SaveBlock2`.

Still untested:

- A physical cartridge with an RTC, including recovering a chip that has lost power. The test fakes that report, so the reset has never run against such a chip.
- A board without GPIO hardware, and emulators other than mGBA. An emulator may decide differently whether to provide an RTC.
- Game Link Cable and Wireless Adapter sessions with a partner: trading, battling, the close and reopen inside a session, and a real pulled connection.
- Any wireless hardware. The child and parent disconnect paths have not run.
- The clock reading the chip again after a wireless link has ended on real hardware, where the adapter powers down over several frames.
- Pal Park, including whether the record survives a DS write.
