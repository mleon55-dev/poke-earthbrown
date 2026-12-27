# EarthBrown cartridge, save, and link compatibility

EarthBrown must fit a standard GBA Game Pak, retain the retail FireRed save format, preserve existing multiplayer with retail Generation III cartridges, and support one-way Pal Park migration to retail Generation IV DS games. Check these requirements whenever a change touches the ROM header, save layout, Pokémon data, link code, or networked battle rules.

## ROM and save limits

| Component | Limit and implication |
| --- | --- |
| ROM address space | **32 MiB** from `0x08000000` through `0x09FFFFFF`. The linker scripts already set this limit. Retail English FireRed 1.1 ships as a **16 MiB** image. Measure linked content and final image size before estimating how much room Johto has. Use the roadmap's **28 MiB** working target and check the intended board's capacity. |
| ROM padding | The current Makefile uses `objcopy --pad-to 0x09000000`, which fills to the 16 MiB boundary from the ROM base. It sets a minimum extent and does not truncate a larger linked image. If the cartridge writer requires a full 32 MiB image, use `0x0A000000` as the end address for EarthBrown's build. `gbafix` sets the cartridge header in this build. |
| Save memory | **128 KiB** (`0x20000` bytes) of banked Flash, with **32 sectors of 4 KiB**. Both ROM and Flash limits apply independently. The intended board must expose the 1 Mbit Flash interface to both the GBA game and the DS Slot-2 reader/writer. |

[GBA memory map](https://gbadev.net/gbadoc/memory.html) · [GBA backup types](https://problemkaputt.de/gbatek.htm#gbacartbackupids) · [FireRed 1.1 ROM catalog](https://data.spludlow.co.uk/no-intro/no-intro/Nintendo%20-%20Game%20Boy%20Advance/Pokemon%20-%20FireRed%20Version%20%28USA%2C%20Europe%29%20%28Rev%201%29) · [Linker ROM region](../ld_script.ld#L4) · [Build rule](../Makefile#L386) · [GNU objcopy options](https://sourceware.org/binutils/docs/binutils/objcopy.html)

The earlier 11–12 MiB content estimate is unverified for this checkout. The EEPROM examples in the supplied notes confuse bits with bytes. The GBA backup types in question are **512 bytes** and **8 KiB** of EEPROM, or 4 and 64 Kbit. FireRed uses separate 128 KiB Flash. [GBA backup types](https://rust-console.github.io/gbatek-gbaonly/)

## Save data that must survive the DS round trip

The save has **two rotating copies of 14 sectors each**, plus two Hall of Fame sectors and two Trainer Tower sectors. A normal sector carries up to **3,968 bytes** of payload. The logical sector IDs, signatures, checksums, counters, block sizes, and offsets are part of compatibility. The retail packing stores 14 PC boxes with 30 Pokémon per box. Keep the boxed Pokémon records at 80 bytes and party records at 100 bytes. [Sector definitions](../include/save.h#L6) · [Save layout and size checks](../src/save.c#L43) · [PC storage](../include/pokemon_storage_system.h#L7) · [Pokémon records](../include/pokemon.h#L105)

| Block | Current English FRLG size | Assigned payload capacity | Difference |
| --- | ---: | ---: | ---: |
| `SaveBlock2` | 3,876 bytes (`0xF24`) | 3,968 bytes | 92 bytes |
| `SaveBlock1` | 15,720 bytes (`0x3D68`) | 15,872 bytes | 152 bytes |
| `PokemonStorage` | 33,744 bytes (`0x83D0`) | 35,712 bytes | 1,968 bytes |

These differences describe space outside the existing logical blocks. Keep their sizes and checksum coverage fixed for EarthBrown. A DS migration can rewrite an entire rotating slot and preserve only the logical payload, so keep EarthBrown state within that payload. Avoid using sector padding, the unused part of the footer, the backup slot, or the Hall of Fame and Trainer Tower sectors for expansion data. [Current block dimensions](../include/global.h#L327) · [SaveBlock1 layout](../include/global.h#L759) · [Pal Park flash write and validation analysis](https://ethanplant.ca/writing/pal-park/)

Before allocating persistent state, inventory unused event flags and variables and record their assignments. If a feature needs more room, audit an existing serialized reserve such as `SaveBlock1.unused_348C` before claiming it. Give each allocation a purpose, byte count, and initialization rule. Ferry access, quest steps, ticket awards, and extra roamer records are the first features to budget. Keep them outside the Pokémon records and reserve space within existing blocks without moving their fields. Compare compiled layouts with English FireRed 1.1 and verify that the custom state survives a real Pal Park write. [SaveBlock1 reserves](../include/global.h#L790)

## Retail cartridge identification and Pokémon data

- **ROM identity.** Keep the English FireRed game code `BPRE` and a valid standard GBA header for the Pal Park compatible build. The title screen and ROM filename can identify EarthBrown. Retail DS games use built-in GBA game codes, so migration will be offered under FireRed's name. Platinum also reads the Game Freak metadata at ROM offset `0x100` for FireRed and LeafGreen. Preserve that structure, its position, and valid sizes, offsets, and data pointers when linking. [Game-code configuration](../config.mk#L27) · [Game Freak ROM header](../src/rom_header_gf.c#L91) · [Platinum cartridge detection](https://ethanplant.ca/writing/pal-park/)
- **Exported Pokémon.** Preserve the existing Generation III species and move mappings, held item, Ability, Ball, and language IDs, Pokémon record encoding, and origin fields. Valid species are the retail species entries, with holes and special values in the index table. Move `0` is empty and the last real move is `354`. Keep EarthBrown-specific data out of exchanged Pokémon. Check that Johto-caught Pokémon use retail-safe fields on the wire. Pal Park will display FireRed-origin Pokémon as from Kanto. [Species constants](../include/constants/species.h) · [Move constants](../include/constants/moves.h) · [Pal Park origin display](https://bulbapedia.bulbagarden.net/wiki/Pal_Park#Pokémon)
- **Link behavior.** Keep retail packet layouts, game/version identifiers, receptionists, and progression gates such as Celio's Network Machine. Preserve retail calculations, move effects, turn ordering, and RNG consumption in link battles wherever EarthBrown changes could make the two consoles resolve a turn differently. A new single-player mechanic can use its own local rules while link battles use the retail path. Test both as host and guest, including links with more than two players where a retail mode supports it. [Link activities](../include/constants/union_room.h#L21) · [Link battle version handling](../src/battle_main.c#L880) · [Retail trade compatibility](https://bulbapedia.bulbagarden.net/wiki/Trade#Generation_III)

## Hardware test matrix

Use the intended EarthBrown cartridge, stock retail games, and disposable test saves. Start with a known working stock FireRed cartridge as a control when diagnosing hardware. Record the console, board, game and language, transport, save state, and result. Compatibility stays a release target until the corresponding tests pass on physical hardware.

| Partner or feature | Acceptance check |
| --- | --- |
| GBA Game Link Cable with FireRed, LeafGreen, Ruby, Sapphire, and Emerald | Trade both ways with each title after the normal unlocks. Include a Kanto catch, a Johto catch, and a supported trade evolution with a held item. Save and reboot both games. Finish a single battle and exercise supported double and multi battles, including a turn where a single-player fix would change an outcome. Check cancellation and disconnect handling. |
| GBA Wireless Adapter with FireRed, LeafGreen, and Emerald | Exercise each retail-supported trade and battle mode and shared Union Room features, including chat and Trainer Card viewing. Preserve partner restrictions and test both initiation directions. Ruby and Sapphire use the cable. |
| Other player interactions | Verify shared Berry Crush, Pokémon Jump, and Dodrio Berry Picking with retail partners at the required player counts. Check any existing player-to-player Wonder Card or News sharing with fixtures the base games accept. Exercise the activities exposed by the retail compatibility matrix. |
| DS Pal Park with Diamond, Pearl, Platinum, HeartGold, and SoulSilver | Use a DS or DS Lite with the EarthBrown cartridge in Slot 2 and the English retail DS game in Slot 1. Unlock and visit Pal Park. Confirm recognition, select six eligible boxed Pokémon, complete migration and the Catching Show, then boot EarthBrown and confirm only those Pokémon were removed. Verify both save slots still work and that unrelated boxes, the party, Johto access, quest flags, and roamer progress survived the DS write. Repeat across all five titles. |
| Save recovery and 32 MiB board operation | Exercise content beyond the 16 MiB boundary once the build uses it. Save in every region and power-cycle. Check the alternate slot and interrupted-save recovery with test data. If GameCube compatibility is tracked, test Colosseum, XD, and Pokémon Box on their own hardware path. |

[GBA link modes](https://www.videogamemanual.com/gba/Pokemon%20-%20FireRed%20Version%20%28USA%29.pdf#page=58) · [Union Room activities](https://bulbapedia.bulbagarden.net/wiki/Union_Room) · [Joyful Game Corner](https://bulbapedia.bulbagarden.net/wiki/Joyful_Game_Corner) · [Pal Park rules and hardware](https://bulbapedia.bulbagarden.net/wiki/Pal_Park) · [DS Flash writes during migration](https://ethanplant.ca/writing/pal-park/)

Pal Park migration is one-way. Its normal eligibility rules still apply, including the restrictions on Eggs and Pokémon with HM moves. Matching-language retail carts are the baseline for this English project. Run the first hardware migration early with the candidate board to establish that the DS can both read and write its Flash before depending on it for the full region. A board that boots and saves on GBA still needs this DS test. [Pal Park migration requirements](https://bulbapedia.bulbagarden.net/wiki/Pal_Park) · [Cartridge Flash compatibility analysis](https://ethanplant.ca/writing/pal-park/)
