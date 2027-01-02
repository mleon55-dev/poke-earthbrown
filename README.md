# Pokémon EarthBrown

Pokémon EarthBrown is my personal GBA project built on the FireRed and LeafGreen decompilation. The goal is to fix bugs, add quality-of-life updates, and combine both versions’ wild encounters into one playable game.

The name **EarthBrown** comes from combining the colors red and green, reflecting the project's roots in FireRed and LeafGreen.

The planned expansion adds **Johto as postgame content** alongside the existing Sevii Islands. After completing the Pokémon League and the Sevii Islands’ Celio quest, players will be able to board the **S.S. Anne** in Vermilion City for passage to Johto. The **Seagallop Ferries** will continue serving the Sevii Islands and their ticketed destinations. The plan includes return travel, regional challenges, and quests for Raikou, Entei, and Suicune.

The original starter and fossil choices will remain meaningful, with later opportunities to obtain the alternatives. The roadmap also covers gift Pokémon, a trade evolution service, an in-game clock with day and night lighting, stronger Johto encounters, and Vs. Seeker rematches on routes and inside the S.S. Anne.

The planned Mt. Moon event adds a postgame Jirachi encounter, warning NPCs at both entrances, and stronger wild encounters until the event ends. See the [roadmap](docs/earthbrown-roadmap.md#jirachi-at-mt-moon) for the proposed unlock and cleanup rules.

## Development status

The Roaming Roar, roaming IV, roamer status-width, and Mail corruption fixes have passed review with mGBA regression coverage. Physical cartridge, retail link play, and DS Pal Park verification remain on the [compatibility to-do list](docs/bug-fix-checklist.md#mail-and-roamer-compatibility-testing).

Run `python tests/mail/run.py` and `python tests/roamer/run.py` for the emulator regressions using the harness prerequisites.

## Build EarthBrown

Follow the [installation and compilation instructions](INSTALL.md) to set up the toolchain. Then run `make earthbrown` from the repository root. The generated ROM is `pokeearthbrown.gba` in that directory.

## Legendary event tickets

The Switch rereleases award the Mystic Ticket and Aurora Ticket after entering the Hall of Fame under their ticket-award conditions. The GBA base already contains the items, island maps, and ferry routes. EarthBrown awards both in its GBA build, without external event distributions.

| Ticket | Destination | Pokémon |
| --- | --- | --- |
| Mystic Ticket | Navel Rock | Ho-Oh and Lugia until their Johto encounters are ready |
| Aurora Ticket | Birth Island | Deoxys |

Entering the Hall of Fame puts both tickets in the Key Items pocket. A save that already cleared the League gets any missing ticket on Continue. Each ticket is checked on its own, and one that does not fit in the Bag is tried again at the next Continue or League clear. The Vermilion ferry offers both islands once you have the Rainbow Pass.

The Mystic Ticket is temporary. `EARTHBROWN_MYSTIC_TICKET` in [include/constants/earthbrown.h](include/constants/earthbrown.h) is `1` by default. Set it to `0` and run `make earthbrown` once the Johto encounters ship: the build then skips the Mystic Ticket award and drops Navel Rock from the Vermilion ferry, even for a save that already holds the ticket. The ticket stays in the Bag, the ferry back from Navel Rock still runs, and the Aurora Ticket is unaffected.

Once Bell Tower and Whirl Islands are implemented and tested, Ho-Oh and Lugia will move to those locations. Birth Island remains Deoxys's home. The S.S. Aqua will offer a Faraway Island expedition for Mew after the Old Sea Map clue quest and proposed 150-species caught requirement.

See the [EarthBrown roadmap](docs/earthbrown-roadmap.md) for milestones and planned verification. Johto travel and the additional event quests are planned.

## Altering Cave

In EarthBrown, all nine Altering Cave Pokémon appear together in ordinary wild encounters, with no Mystery Gift, clock or trade. The cave is where it was: Outcast Island off Six Island, reached with the Rainbow Pass and Surf.

| Pokémon | Level | Share of encounters |
| --- | --- | --- |
| Mareep | 7 | 20% |
| Pineco | 25 | 20% |
| Houndour | 14 | 10% |
| Teddiursa | 26 | 10% |
| Aipom | 22 | 10% |
| Shuckle | 24 | 10% |
| Smeargle | 20 or 26 | 8% |
| Stantler | 20 or 28 | 6% |
| Zubat | 6 or 14 | 6% |

The Pokédex area screen marks Altering Cave for all of them. This also applies to existing saves, including one that holds a Mystery Gift selection for the cave; the selection stays in the save and EarthBrown does not use it. Run `python tests/alteringcave/run.py` for the emulator regression.

## Cartridge and multiplayer compatibility

EarthBrown targets a standard GBA cartridge with up to **32 MiB of ROM** and a separate **128 KiB Flash save**. Compatibility with retail Generation III games for trades, battles, and their existing shared multiplayer activities is a release requirement. So is one-way migration into retail Diamond, Pearl, Platinum, HeartGold, and SoulSilver through Pal Park. The save format, link protocol, and physical cartridge requirements apply throughout development. [Compatibility requirements and test matrix](docs/earthbrown-compatibility.md)

## Upstream FireRed and LeafGreen build information

This is a decompilation of English Pokémon FireRed and LeafGreen.

It builds the following ROM images:

* [**pokefirered.gba**](https://datomatic.no-intro.org/?page=show_record&s=23&n=1616) `sha1: 41cb23d8dccc8ebd7c649cd8fbb58eeace6e2fdc`
* [**pokeleafgreen.gba**](https://datomatic.no-intro.org/?page=show_record&s=23&n=1617) `sha1: 574fa542ffebb14be69902d1d36f1ec0a4afd71e`
* [**pokefirered_rev1.gba**](https://datomatic.no-intro.org/?page=show_record&s=23&n=1672) `sha1: dd5945db9b930750cb39d00c84da8571feebf417`
* [**pokeleafgreen_rev1.gba**](https://datomatic.no-intro.org/index.php?page=show_record&s=23&n=1668) `sha1: 7862c67bdecbe21d1d69ce082ce34327e1c6ed5e`
* [**pokefirered_switch.gba**](https://datomatic.no-intro.org/index.php?page=show_record&s=23&n=x550) `sha1: baa452d0b24629dd7782cfc07a8984085dde1311`
* [**pokeleafgreen_switch.gba**](https://datomatic.no-intro.org/index.php?page=show_record&s=23&n=x551) `sha1: 62b9fc77549dbc67032eb6cbd0ea6ad3b825690f`

To set up the repository, see [INSTALL.md](INSTALL.md).

For contacts and other pret projects, see [pret.github.io](https://pret.github.io/).
