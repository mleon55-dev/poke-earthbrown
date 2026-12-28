# EarthBrown wild encounter audit

Audited on 2026-12-27 at commit `2a81977fc`, before any FireRed and LeafGreen merge. No encounter table, script or game code was changed.

**This audit is the historical baseline.** Its findings, representative cases and generated tables describe EarthBrown as it stood then. Species added since are listed under [Current coverage](#current-coverage), and placements are tracked in the [merge plan](earthbrown-encounter-merge-plan.md).

## Current coverage

<!-- BEGIN CURRENT (python tests/encounteraudit/run.py --write) -->

| Counting rule | Baseline | After batch 1 | After batch 2 | Current |
| --- | --- | --- | --- | --- |
| Species catchable in the wild, normal offline play | 113 | 116 | 125 | 130 |

Gained: Sandshrew, Sandslash, Vulpix, Bellsprout, Weepinbell, Slowpoke, Slowbro, Muk, Kingler, Staryu, Magmar, Pinsir, Marill, Misdreavus, Sneasel, Remoraid, Mantine. Lost: none. No species' earliest gate moved later. Still missing: none.

| Added species | Earliest gate | Current EarthBrown wild locations |
| --- | --- | --- |
| Sandshrew | M02 | Walk Lv 8-10: Route 4 |
| Sandslash | M08 | Walk Lv 44: Route 23 |
| Vulpix | M04 | Walk Lv 18: Route 7, Route 8 |
| Bellsprout | M02 | Walk Lv 13: Route 24; Walk Lv 12-13: Route 25 |
| Weepinbell | M06 | Walk Lv 28-30: Route 14, Route 15 |
| Slowpoke | M07 | Walk Lv 29: Seafoam Islands 1F; Walk Lv 31: Seafoam Islands B1F |
| Slowbro | M07 | Walk Lv 32: Seafoam Islands B3F/B4F |
| Muk | M07 | Walk Lv 32: Pokémon Mansion 3F; Walk Lv 34: Pokémon Mansion B1F |
| Kingler | M06 | Super Rod Lv 25-35: Route 19, Route 20 |
| Staryu | M06 | Super Rod Lv 15-25: Vermilion City, Cinnabar Island |
| Magmar | M09 | Walk Lv 38-40: Mt. Ember Exterior (Strength from Kindle Road) |
| Pinsir | M06 | Walk Lv 23: Safari Zone Center (Safari Zone fee) |
| Marill | M12 | Surf Lv 10-20: Six Island: Ruin Valley |
| Misdreavus | M12 | Walk Lv 20-22: Five Island: Lost Cave Rooms 11-14 |
| Sneasel | M12 | Walk Lv 30: Four Island: Icefall Cave B1F |
| Remoraid | M12 | Super Rod Lv 15-25: Five Island: Resort Gorgeous, Five Island: Water Labyrinth, Seven Island: Tanoby Ruins |
| Mantine | M12 | Surf Lv 35-40: Seven Island: Trainer Tower, Seven Island: Tanoby Ruins |

<!-- END CURRENT -->

## Findings

| | FireRed | LeafGreen | Retail union | EarthBrown |
| --- | --- | --- | --- | --- |
| Species catchable in the wild, normal offline play | 105 | 105 | 122 | **113** |

- **The roadmap's 130 is a table-data count.** It includes eight Altering Cave species (Mareep, Pineco, Houndour, Teddiursa, Aipom, Shuckle, Stantler, Smeargle) whose retail tables were never distributed. 122 offline species plus those eight is 130.
- **EarthBrown has 113:** FireRed's 105 plus the eight from its Altering Cave override.
- **17 species are missing, and they are exactly the LeafGreen exclusives:** Sandshrew, Sandslash, Vulpix, Bellsprout, Weepinbell, Slowpoke, Slowbro, Muk, Kingler, Staryu, Magmar, Pinsir, Marill, Misdreavus, Sneasel, Remoraid, Mantine.
- **15 of them cannot be obtained on one save.** Kingler and Muk have no wild encounter but evolve from Krabby and Grimer. No gift, trade, static or breeding route supplies the other 15.
- **The gaps also block six species outside the union:** Ninetales, Victreebel, Starmie, Azumarill, Octillery and Magby.
- **Some table entries can never trigger:** Route 21 South has a grass table and no grass, and the S.S. Anne's Surf, Good Rod and Super Rod entries need moves or items obtained after the ship leaves. Neither changes a count.

## Counting rules

1. A species counts once, however many maps, slots, methods or floors hold it.
2. **FireRed** and **LeafGreen** use their own entries in [wild_encounters.json](../src/data/wild_encounters.json). **EarthBrown** is the FireRed set with `earthbrown_land_mons`, `earthbrown_water_mons` and `earthbrown_fishing_mons` applied, as the [generator template](../src/data/wild_encounters.json.txt) compiles it.
3. The game uses the first table listed for a map ([GetCurrentMapWildMonHeaderId](../src/wild_encounter.c#L176)). Retail can select Altering Cave sets 2-9 through `VAR_ALTERING_CAVE_WILD_SET`, but only an undistributed event sets it, so they are excluded from offline counts. EarthBrown always uses the first table.
4. An entry counts as reachable when its map has a tile or rock that can trigger it and the method is obtainable while the map is open. Progression gates, rods, field moves and the National Dex do not exclude an entry; they set its earliest gate.
5. Unown counts once as a species. Its forms are listed separately.
6. Gifts, starters, fossils, trades, static battles, roamers, evolution and breeding are not wild encounters. They are listed under [Obtainable without a wild encounter](#obtainable-without-a-wild-encounter).

## Rerunning the audit

```
python tests/encounteraudit/run.py
```

```
python tests/encounteraudit/run.py --write
```

The first command checks that the generated tables match the current source and fails if they do not. It also fails if current EarthBrown loses a baseline species, opens one later, or gains anything outside `MERGED` in the script. Each batch is checked the same way against the state before it: batch 2 must add exactly its nine species to the 116-species first-batch state, and batch 3 exactly its five to the 125-species second-batch state. The second regenerates the tables; the prose is written by hand. The baseline is the FireRed tables plus the Altering Cave override. It needs only Python. If `pokeearthbrown.gba` and `pokefirered_rev1.gba` have been built, it also reads `gWildMonHeaders` out of each ROM and compares every selected table with the JSON, slot for slot. At the baseline both matched (1,007 and 999 map, method and species rows). No LeafGreen ROM was built, so LeafGreen results come from the JSON alone.

## How each result was established

| Result | Basis |
| --- | --- |
| Species sets, counts, level ranges, rod slots, Unown forms | Table data, `sUnownLetterSlots` and the selection code, checked against the built ROMs for EarthBrown and FireRed |
| Unreachable entries | Tile analysis (encounter tiles on each map) plus the S.S. Anne departure script |
| Route 16 grass before Snorlax, Altering Cave access, Dunsparce Tunnel | Tile analysis of collision, obstacles and layouts, asserted by the script |
| Which gate opens each map, and the gate order | Manual review of scripts and map connections, recorded in `MILESTONES` and `MAP_GATE` in the script |
| Non-wild routes | Manual list in `SOURCES`, with the script checking that each named file holds the species or trade |

**Nothing was verified in-game for this audit.** The source settled each case examined, so no mGBA run was needed. The existing `tests/alteringcave` harness is recorded as passing in the [compatibility notes](earthbrown-compatibility.md#retail-cartridge-identification-and-pokémon-data); it was not rerun.

The gates follow one legal play order. Sabrina, Erika and the Silph Co. clear can happen at other points, and Giovanni can be beaten before sailing to One Island. A player who skips the Marsh Badge gets Rock Smash later than M09. Route 23's water opens before its M08 grass, which changes no species' earliest gate.

Route 19 is one exception to the map gates. Its beach can be reached from Fuchsia and fished before Surf, so its Good and Super Rod tables open at M06 while the rest of the map opens at M07. This was added on 2026-12-28 with the Surf and fishing batch. It changes no count; it adds Route 19 to the M06 rod locations in the baseline species table. The script asserts the shore from the map layout.

### Representative cases

| Case | Result | Status |
| --- | --- | --- |
| Version exclusive | Growlithe: EarthBrown Routes 7 and 8 at M04. Vulpix: missing; LeafGreen Routes 7 and 8 and Pokémon Mansion | Matches |
| Rod-gated | Horsea: Good or Super Rod only, M06 | Matches |
| Safari Zone | Chansey: Safari Zone Center and North walking, M06 | Matches |
| Sevii gate | Dunsparce: Three Island Port only, M11; the tunnel connects only in its post-National Dex layout | Matches |
| Tanoby Unown | M13; all 28 forms across seven chambers | Matches |
| Altering Cave override | Mareep and seven others at M12 by Surf; ROM table matches the override | Matches |

## Open questions

1. **S.S. Anne return.** The roadmap brings the ship back for Johto. If `SSAnne_Exterior` becomes visitable again, its Surf and rod entries become reachable. That would add no species today, but the merge should decide whether to keep, change or remove that table.
2. **Route 21 South grass.** A species placed in this table during the merge would be unobtainable. Keep new entries out of it or add grass.
3. **Meaning of "retail coverage".** 122 is what retail offers offline and 130 is what its data holds. EarthBrown already offers the extra eight, so the merge target is 130.
4. **Gates are not playtested.** The gate IDs are source-reviewed. The tile analysis ignores NPCs and one-off script blockers, so a playthrough is still the way to confirm the order.
5. **One-save choices.** Starters, fossils, Dojo gifts and roamers remain exclusive, and trade and time-of-day evolutions remain unavailable. These are tracked in the roadmap and were not changed here.

## Generated tables

<!-- BEGIN GENERATED (python tests/encounteraudit/run.py --write) -->

### Counts

| Counting rule | FireRed | LeafGreen | Retail union | EarthBrown |
| --- | --- | --- | --- | --- |
| Table data: every encounter table, including all nine Altering Cave sets | 113 | 113 | 130 | 113 |
| **Normal offline play**: selected tables, reachable entries only | 105 | 105 | 122 | 113 |

Shared offline species: 88. FireRed only: 17. LeafGreen only: 17. Event-only Altering Cave species: 8. Missing from EarthBrown: 17.

Species per method, normal offline play. A species can appear in several rows.

| Method | FireRed | LeafGreen | Retail union | EarthBrown |
| --- | --- | --- | --- | --- |
| Walk | 87 | 86 | 100 | 95 |
| Surf | 11 | 12 | 16 | 11 |
| Old Rod | 1 | 1 | 1 | 1 |
| Good Rod | 5 | 5 | 5 | 5 |
| Super Rod | 14 | 16 | 20 | 14 |
| Rock Smash | 4 | 4 | 4 | 4 |
| Safari Zone (all methods) | 22 | 22 | 24 | 22 |

### Progression gates

| ID | Gate | Player requirement | Source reviewed |
| --- | --- | --- | --- |
| M01 | Pokédex and Poké Balls | Deliver Oak's Parcel | data/maps/PalletTown_ProfessorOaksLab/scripts.inc:680; data/maps/ViridianCity/scripts.inc:7 |
| M02 | Boulder Badge | Beat Brock, which opens Route 3 | data/maps/PewterCity_Gym/scripts.inc:15-16 |
| M03 | S.S. Ticket | Help Bill, which opens Route 5 and Vermilion; Old Rod available | data/maps/Route25_SeaCottage/scripts.inc:104; data/maps/CeruleanCity/scripts.inc:7-14 |
| M04 | Cut | HM01 from the S.S. Anne captain and the Cascade Badge; the ship leaves | data/maps/SSAnne_CaptainsOffice/scripts.inc:18-21; data/scripts/field_moves.inc:4 |
| M05 | Silph Scope | Clear the Rocket Hideout; Tower ghosts become catchable | data/maps/RocketHideout_B4F/scripts.inc:43; src/battle_setup.c:221-231 |
| M06 | Poké Flute | Free Mr. Fuji; Fuchsia, Safari Zone, Good Rod and Super Rod | data/maps/LavenderTown_VolunteerPokemonHouse/scripts.inc:11; data/maps/Route12/scripts.inc:16 |
| M07 | Surf | HM03 from the Safari Zone and the Soul Badge | data/maps/SafariZone_SecretHouse/scripts.inc:11; src/field_control_avatar.c:605 |
| M08 | Marsh Badge | Beat Sabrina; used by Route 23's guard and Rock Smash | data/maps/SaffronCity_Gym/scripts.inc:17; data/scripts/field_moves.inc:62 |
| M09 | Tri-Pass | Beat Blaine and sail with Bill to Islands 1-3; HM06 Rock Smash | data/maps/CinnabarIsland_Gym/scripts.inc:59-61; data/maps/OneIsland_PokemonCenter_1F/scripts.inc:109 |
| M10 | Earth Badge | Beat Giovanni and enter Victory Road | data/maps/ViridianCity_Gym/scripts.inc:20; Route23_EventScript_EarthBadgeGuardTrigger |
| M11 | National Dex | Hall of Fame, 60 species caught, One Island visited | data/maps/PalletTown_ProfessorOaksLab/scripts.inc:907-908 |
| M12 | Rainbow Pass | Deliver the Ruby to Celio; Islands 4-7 | data/maps/OneIsland_PokemonCenter_1F/scripts.inc:323 |
| M13 | Tanoby Key | Solve the boulder puzzle in Sevault Canyon | data/maps/SevenIsland_SevaultCanyon_TanobyKey/scripts.inc:128; src/wild_encounter.c:212 |
| M14 | Network Machine | Deliver the Sapphire to Celio; Cerulean Cave opens | data/maps/OneIsland_PokemonCenter_1F/scripts.inc:276 |

### Missing from EarthBrown

All 17 are confirmed omissions: no EarthBrown table of any kind holds them. The source column lists every LeafGreen location.

| Species | Earliest gate | LeafGreen wild source | EarthBrown non-wild route |
| --- | --- | --- | --- |
| Sandshrew | M02 | Walk Lv 6-12: Route 4; Walk Lv 17-19: Route 8; Walk Lv 11-17: Route 9, Route 10; Walk Lv 12-15: Route 11; Walk Lv 32-34: Route 23 | None on one save |
| Sandslash | M08 | Walk Lv 44: Victory Road 1F/3F (Strength); Walk Lv 46: Victory Road 2F (Strength); Walk Lv 44: Route 23 | None on one save |
| Vulpix | M04 | Walk Lv 30-32: Pokémon Mansion 1F/2F/3F/B1F; Walk Lv 18-20: Route 7; Walk Lv 15-18: Route 8 | None on one save |
| Bellsprout | M02 | Walk Lv 30: Three Island: Berry Forest; Walk Lv 30-32: Two Island: Cape Brink; Walk Lv 31: Three Island: Bond Bridge; Walk Lv 44: Six Island: Water Path; Walk Lv 13-16: Route 5, Route 6; Walk Lv 19-22: Route 7; Walk Lv 22-26: Route 12, Route 13, Route 14, Route 15; Walk Lv 12-14: Route 24, Route 25 | None on one save |
| Weepinbell | M06 | Walk Lv 35: Three Island: Berry Forest; Walk Lv 36-38: Two Island: Cape Brink; Walk Lv 36: Three Island: Bond Bridge; Walk Lv 48: Six Island: Water Path; Walk Lv 28-30: Route 12, Route 13, Route 15; Walk Lv 30: Route 14 | None on one save |
| Slowpoke | M06 | Walk Lv 26-33: Seafoam Islands 1F; Walk Lv 29-31: Seafoam Islands B1F; Walk Lv 30-32: Seafoam Islands B2F/B3F; Walk Lv 32: Seafoam Islands B4F; Walk Lv 31: Three Island: Berry Forest, Two Island: Cape Brink, Three Island: Bond Bridge; Walk Lv 41: Four Island: Icefall Cave Entrance, Four Island: Icefall Cave Back, Five Island: Meadow, Six Island: Water Path, Six Island: Ruin Valley, Seven Island: Sevault Canyon Entrance; Walk Lv 34: One Island: Kindle Road (Surf); Walk Lv 31: One Island: Treasure Beach (Surf); Surf Lv 20-40: Safari Zone Center, Safari Zone East, Safari Zone North, Safari Zone West (Safari Zone fee); Surf Lv 30-50: Cerulean Cave 1F; Surf Lv 40-60: Cerulean Cave B1F; Surf Lv 30-40: Seafoam Islands B3F/B4F; Surf Lv 5-40: Three Island: Berry Forest, Two Island: Cape Brink, Celadon City; Surf Lv 5-35: Four Island: Icefall Cave Entrance, Four Island; Surf Lv 20-40: Route 6, Route 22, Route 23, Route 25, Viridian City, Fuchsia City; Super Rod Lv 15-35: Safari Zone Center, Safari Zone East, Safari Zone North, Safari Zone West (Safari Zone fee); Super Rod Lv 15-35: Cerulean Cave 1F, Three Island: Berry Forest, Four Island: Icefall Cave Entrance, Two Island: Cape Brink, Six Island: Ruin Valley, Route 6, Route 22, Route 23, Route 25, Viridian City, Fuchsia City, Four Island; Super Rod Lv 15-25: Cerulean Cave B1F, Seafoam Islands B3F/B4F; Super Rod Lv 25-35: Four Island: Icefall Cave Back, Three Island: Bond Bridge, Five Island: Resort Gorgeous, Five Island: Water Labyrinth, Five Island: Meadow, Five Island: Memorial Pillar, Six Island: Outcast Island, Six Island: Green Path, Six Island: Water Path, Seven Island: Trainer Tower, Seven Island: Tanoby Ruins, Route 4, Route 10, Route 11, Route 12, Route 13, Route 19, Route 20, Route 21 North, Route 21 South, Route 24, Pallet Town, Cerulean City, Vermilion City, Cinnabar Island, One Island, Five Island; Super Rod Lv 25-35: One Island: Kindle Road, One Island: Treasure Beach (Surf) | None on one save |
| Slowbro | M07 | Walk Lv 33-35: Seafoam Islands B1F; Walk Lv 32-34: Seafoam Islands B2F/B3F/B4F; Walk Lv 37-40: Two Island: Cape Brink; Surf Lv 40-55: Cerulean Cave 1F; Surf Lv 50-65: Cerulean Cave B1F; Surf Lv 35-40: Seafoam Islands B3F/B4F, Three Island: Berry Forest, Two Island: Cape Brink; Super Rod Lv 25-35: Cinnabar Island | None on one save |
| Muk | M07 | Walk Lv 32: Pokémon Mansion 1F/2F/3F; Walk Lv 34: Pokémon Mansion B1F | Evolve Grimer |
| Kingler | M06 | Super Rod Lv 25-35: Four Island: Icefall Cave Back, Three Island: Bond Bridge, Five Island: Resort Gorgeous, Five Island: Water Labyrinth, Five Island: Meadow, Five Island: Memorial Pillar, Six Island: Outcast Island, Six Island: Green Path, Six Island: Water Path, Seven Island: Trainer Tower, Seven Island: Tanoby Ruins, Route 19, Route 20, Route 21 North, Route 21 South, Pallet Town, One Island, Five Island; Super Rod Lv 25-35: One Island: Kindle Road, One Island: Treasure Beach (Surf) | Evolve Krabby |
| Staryu | M06 | Super Rod Lv 15-25: Four Island: Icefall Cave Back, Pallet Town, Vermilion City, Cinnabar Island, One Island, Five Island | None on one save |
| Magmar | M09 | Walk Lv 38-40: Mt. Ember Exterior (Strength from Kindle Road) | None on one save |
| Pinsir | M06 | Walk Lv 23: Safari Zone Center (Safari Zone fee); Walk Lv 28: Safari Zone East (Safari Zone fee) | None on one save (LeafGreen also sells it at the Game Corner) |
| Marill | M12 | Walk Lv 15: Six Island: Ruin Valley; Surf Lv 5-15: Four Island: Icefall Cave Entrance; Surf Lv 5-25: Six Island: Ruin Valley, Four Island | None on one save |
| Misdreavus | M12 | Walk Lv 22: Five Island: Lost Cave Rooms 1-10; Walk Lv 15-22: Five Island: Lost Cave Rooms 11-14 | None on one save |
| Sneasel | M12 | Walk Lv 30: Four Island: Icefall Cave 1F/B1F | None on one save |
| Remoraid | M12 | Super Rod Lv 15-25: Five Island: Resort Gorgeous, Five Island: Water Labyrinth, Five Island: Meadow, Five Island: Memorial Pillar, Six Island: Outcast Island, Six Island: Green Path, Six Island: Water Path, Seven Island: Trainer Tower, Seven Island: Tanoby Ruins | None on one save |
| Mantine | M12 | Surf Lv 35-40: Seven Island: Trainer Tower, Seven Island: Tanoby Ruins | None on one save |

Adding the missing species would also open these evolutions or babies, which no retail wild table holds: Ninetales, Victreebel, Starmie, Azumarill, Octillery, Magby.

### Entries in data that normal play cannot reach

None of these changes a count: every species here also has a reachable entry or is listed above.

| Map | Entries | Why |
| --- | --- | --- |
| S.S. Anne Exterior | Surf: Tentacool; Good Rod: Horsea, Magikarp, Krabby; Super Rod: Horsea, Shellder, Gyarados, Psyduck | the ship has left before this method is obtainable |
| Route 21 South | Walk: Tangela | no encounter tile on the map |
| Six Island: Altering Cave, sets 2-9 | Walk: one species per set | linked into the EarthBrown ROM but never selected; retail needs an undistributed event |

### Unown forms

| Chamber | Forms |
| --- | --- |
| Seven Island: Tanoby Ruins Monean Chamber | A ? |
| Seven Island: Tanoby Ruins Liptoo Chamber | C D H U O |
| Seven Island: Tanoby Ruins Weepth Chamber | N S I E |
| Seven Island: Tanoby Ruins Dilford Chamber | P L J R Q |
| Seven Island: Tanoby Ruins Scufib Chamber | Y T G F K |
| Seven Island: Tanoby Ruins Rixy Chamber | V W X M B |
| Seven Island: Tanoby Ruins Viapois Chamber | Z ! |

All 28 forms are covered. The chambers give Unown at Lv 25 after M13.

### Obtainable without a wild encounter

Species absent from EarthBrown's wild tables that another route provides. Evolution and breeding rows follow from the sources above them and from `src/data/pokemon/evolution.h`. Starter, fossil, Dojo and roamer choices still apply, so one save cannot take every row. Breeding needs the Four Island Day Care (M12) and a compatible partner such as Ditto.

| Species | Route |
| --- | --- |
| Bulbasaur | Starter (one of three per save) |
| Ivysaur | Evolve Bulbasaur |
| Venusaur | Evolve Ivysaur |
| Charmander | Starter (one of three per save) |
| Charmeleon | Evolve Charmander |
| Charizard | Evolve Charmeleon |
| Squirtle | Starter (one of three per save) |
| Wartortle | Evolve Squirtle |
| Blastoise | Evolve Wartortle |
| Butterfree | Evolve Metapod |
| Beedrill | Evolve Kakuna |
| Pidgeot | Evolve Pidgeotto |
| Raichu | Evolve Pikachu |
| Nidoqueen | Evolve Nidorina |
| Nidoking | Evolve Nidorino |
| Clefable | Evolve Clefairy |
| Wigglytuff | Evolve Jigglypuff |
| Vileplume | Evolve Gloom |
| Arcanine | Evolve Growlithe |
| Poliwrath | Evolve Poliwhirl |
| Farfetch'd | In-game trade for Spearow, Vermilion City |
| Dodrio | Evolve Doduo |
| Muk | Evolve Grimer |
| Cloyster | Evolve Shellder |
| Kingler | Evolve Krabby |
| Exeggutor | Evolve Exeggcute |
| Hitmonlee | Saffron Dojo gift (one of two) |
| Hitmonchan | Saffron Dojo gift (one of two) |
| Lickitung | In-game trade for Golduck, Route 18 |
| Rhydon | Evolve Rhyhorn |
| Mr. Mime | In-game trade for Abra, Route 2 |
| Jynx | In-game trade for Poliwhirl, Cerulean City |
| Eevee | Celadon Mansion gift |
| Vaporeon | Evolve Eevee |
| Jolteon | Evolve Eevee |
| Flareon | Evolve Eevee |
| Porygon | Game Corner prize |
| Omanyte | Helix Fossil (Helix or Dome per save) |
| Omastar | Evolve Omanyte |
| Kabuto | Dome Fossil (Helix or Dome per save) |
| Kabutops | Evolve Kabuto |
| Aerodactyl | Old Amber revival |
| Snorlax | Static, Routes 12 and 16 |
| Articuno | Static legendary, Seafoam Islands |
| Zapdos | Static legendary, Power Plant |
| Moltres | Static legendary, Mt. Ember |
| Dragonite | Evolve Dragonair |
| Mewtwo | Static legendary, Cerulean Cave |
| Furret | Evolve Sentret |
| Ledian | Evolve Ledyba |
| Ariados | Evolve Spinarak |
| Crobat | Evolve Golbat |
| Pichu | Breed Pikachu |
| Cleffa | Breed Clefairy |
| Igglybuff | Breed Jigglypuff |
| Togepi | Water Labyrinth Egg |
| Togetic | Evolve Togepi |
| Xatu | Evolve Natu |
| Flaaffy | Evolve Mareep |
| Ampharos | Evolve Flaaffy |
| Bellossom | Evolve Gloom |
| Skiploom | Evolve Hoppip |
| Jumpluff | Evolve Skiploom |
| Quagsire | Evolve Wooper |
| Forretress | Evolve Pineco |
| Ursaring | Evolve Teddiursa |
| Piloswine | Evolve Swinub |
| Houndoom | Evolve Houndour |
| Donphan | Evolve Phanpy |
| Tyrogue | Breed Hitmonchan |
| Hitmontop | Evolve Tyrogue |
| Smoochum | Breed Jynx |
| Elekid | Breed Electabuzz |
| Blissey | Evolve Chansey |
| Raikou | Roamer (one per save, picked by starter) |
| Entei | Roamer (one per save, picked by starter) |
| Suicune | Roamer (one per save, picked by starter) |
| Pupitar | Evolve Larvitar |
| Tyranitar | Evolve Pupitar |
| Lugia | Static legendary, Navel Rock (Mystic Ticket) |
| Ho-Oh | Static legendary, Navel Rock (Mystic Ticket) |
| Deoxys | Static legendary, Birth Island (Aurora Ticket) |

Needs another game, from a parent this save can hold: Alakazam from Kadabra (trade), Machamp from Machoke (trade), Golem from Graveler (trade), Gengar from Haunter (trade), Politoed from Poliwhirl (trade), Espeon from Eevee (time of day), Umbreon from Eevee (time of day), Steelix from Onix (trade), Scizor from Scyther (trade), Kingdra from Seadra (trade), Porygon2 from Porygon (trade).

### Species table

One row per species in any retail or EarthBrown encounter table. The location column lists every route that opens at the earliest gate. Level ranges cover all of that species' slots for the method.

| Dex | Species | Retail wild | EarthBrown wild | Gate | Earliest EarthBrown location and method |
| --- | --- | --- | --- | --- | --- |
| 10 | Caterpie | FR, LG | Yes | M01 | Walk Lv 3-5: Viridian Forest; Walk Lv 4-5: Route 2 |
| 11 | Metapod | FR, LG | Yes | M01 | Walk Lv 5: Viridian Forest |
| 13 | Weedle | FR, LG | Yes | M01 | Walk Lv 3-5: Viridian Forest; Walk Lv 4-5: Route 2 |
| 14 | Kakuna | FR, LG | Yes | M01 | Walk Lv 4-6: Viridian Forest |
| 16 | Pidgey | FR, LG | Yes | M01 | Walk Lv 2-5: Route 1, Route 2 |
| 17 | Pidgeotto | FR, LG | Yes | M06 | Walk Lv 29: Route 13, Route 14, Route 15 |
| 19 | Rattata | FR, LG | Yes | M01 | Walk Lv 2-4: Route 1; Walk Lv 2-5: Route 2, Route 22 |
| 20 | Raticate | FR, LG | Yes | M04 | Walk Lv 23-25: Route 16 (Cut; grass east of Snorlax) |
| 21 | Spearow | FR, LG | Yes | M01 | Walk Lv 3-5: Route 22 |
| 22 | Fearow | FR, LG | Yes | M06 | Walk Lv 25-27: Route 17 (Bicycle); Walk Lv 25-29: Route 18 (Bicycle) |
| 23 | Ekans | FR | Yes | M02 | Walk Lv 6-12: Route 4 |
| 24 | Arbok | FR | Yes | M08 | Walk Lv 44: Route 23 |
| 25 | Pikachu | FR, LG | Yes | M01 | Walk Lv 3-5: Viridian Forest |
| 27 | Sandshrew | LG | **No** | — | See Missing from EarthBrown |
| 28 | Sandslash | LG | **No** | — | See Missing from EarthBrown |
| 29 | Nidoran♀ | FR, LG | Yes | M02 | Walk Lv 6: Route 3 |
| 30 | Nidorina | FR, LG | Yes | M06 | Walk Lv 31: Safari Zone Center (Safari Zone fee); Walk Lv 30: Safari Zone North (Safari Zone fee) |
| 32 | Nidoran♂ | FR, LG | Yes | M02 | Walk Lv 6-7: Route 3 |
| 33 | Nidorino | FR, LG | Yes | M06 | Walk Lv 31: Safari Zone Center (Safari Zone fee); Walk Lv 33: Safari Zone East (Safari Zone fee); Walk Lv 30: Safari Zone North, Safari Zone West (Safari Zone fee) |
| 35 | Clefairy | FR, LG | Yes | M02 | Walk Lv 8: Mt. Moon 1F; Walk Lv 10-12: Mt. Moon B2F |
| 37 | Vulpix | LG | **No** | — | See Missing from EarthBrown |
| 39 | Jigglypuff | FR, LG | Yes | M02 | Walk Lv 3-7: Route 3 |
| 41 | Zubat | FR, LG | Yes | M02 | Walk Lv 7-10: Mt. Moon 1F; Walk Lv 8-11: Mt. Moon B2F |
| 42 | Golbat | FR, LG | Yes | M07 | Walk Lv 26-30: Seafoam Islands 1F/B1F/B2F/B3F/B4F |
| 43 | Oddish | FR | Yes | M02 | Walk Lv 12-14: Route 24, Route 25 |
| 44 | Gloom | FR | Yes | M06 | Walk Lv 28-30: Route 12, Route 13, Route 15; Walk Lv 30: Route 14 |
| 46 | Paras | FR, LG | Yes | M02 | Walk Lv 8: Mt. Moon 1F; Walk Lv 5-10: Mt. Moon B1F; Walk Lv 10-12: Mt. Moon B2F |
| 47 | Parasect | FR, LG | Yes | M06 | Walk Lv 30: Safari Zone Center (Safari Zone fee); Walk Lv 25: Safari Zone East (Safari Zone fee) |
| 48 | Venonat | FR, LG | Yes | M06 | Walk Lv 22: Safari Zone Center (Safari Zone fee); Walk Lv 23: Safari Zone West (Safari Zone fee); Walk Lv 24-26: Route 12, Route 13, Route 14, Route 15 |
| 49 | Venomoth | FR, LG | Yes | M06 | Walk Lv 32: Safari Zone North, Safari Zone West (Safari Zone fee) |
| 50 | Diglett | FR, LG | Yes | M03 | Walk Lv 15-22: Diglett's Cave B1F |
| 51 | Dugtrio | FR, LG | Yes | M03 | Walk Lv 29-31: Diglett's Cave B1F |
| 52 | Meowth | FR, LG | Yes | M03 | Walk Lv 10-16: Route 5, Route 6 |
| 53 | Persian | FR, LG | Yes | M09 | Walk Lv 37-40: One Island: Kindle Road, One Island: Treasure Beach (Surf); Walk Lv 37-40: Two Island: Cape Brink, Three Island: Bond Bridge |
| 54 | Psyduck | FR | Yes | M06 | Super Rod Lv 15-35: Safari Zone Center, Safari Zone East, Safari Zone North, Safari Zone West (Safari Zone fee); Super Rod Lv 25-35: Route 4, Route 10, Route 11, Route 12, Route 13, Route 19, Route 24, Pallet Town, Cerulean City, Vermilion City; Super Rod Lv 15-35: Route 6, Route 22, Route 25, Viridian City, Fuchsia City |
| 55 | Golduck | FR | Yes | M07 | Walk Lv 33-35: Seafoam Islands B1F; Walk Lv 32-34: Seafoam Islands B2F/B3F/B4F; Surf Lv 35-40: Seafoam Islands B3F/B4F |
| 56 | Mankey | FR, LG | Yes | M01 | Walk Lv 2-5: Route 22 |
| 57 | Primeape | FR, LG | Yes | M08 | Walk Lv 42: Route 23 |
| 58 | Growlithe | FR | Yes | M04 | Walk Lv 18-20: Route 7; Walk Lv 15-18: Route 8 |
| 60 | Poliwag | FR, LG | Yes | M06 | Good Rod Lv 5-15: Safari Zone Center, Safari Zone East, Safari Zone North, Safari Zone West (Safari Zone fee); Good Rod Lv 5-15: Route 6, Route 22, Route 25, Viridian City, Fuchsia City; Super Rod Lv 15-25: Route 6, Route 22, Route 25, Viridian City |
| 61 | Poliwhirl | FR, LG | Yes | M06 | Super Rod Lv 20-30: Route 6, Route 22, Route 25, Viridian City |
| 63 | Abra | FR, LG | Yes | M02 | Walk Lv 8-12: Route 24; Walk Lv 9-13: Route 25 |
| 64 | Kadabra | FR, LG | Yes | M14 | Walk Lv 55-64: Cerulean Cave 2F; Walk Lv 58-67: Cerulean Cave B1F |
| 66 | Machop | FR, LG | Yes | M04 | Walk Lv 16-17: Rock Tunnel 1F; Walk Lv 17: Rock Tunnel B1F |
| 67 | Machoke | FR, LG | Yes | M09 | Walk Lv 38-40: Mt. Ember Summit Path 2F |
| 69 | Bellsprout | LG | **No** | — | See Missing from EarthBrown |
| 70 | Weepinbell | LG | **No** | — | See Missing from EarthBrown |
| 72 | Tentacool | FR, LG | Yes | M07 | Surf Lv 5-40: Route 4, Route 10, Route 11, Route 12, Route 13, Route 19, Route 20, Route 21 North, Route 21 South, Route 24, Pallet Town, Cerulean City, Vermilion City, Cinnabar Island |
| 73 | Tentacruel | FR, LG | Yes | M09 | Surf Lv 35-40: One Island: Kindle Road, One Island: Treasure Beach (Surf); Surf Lv 35-40: Three Island: Bond Bridge, One Island |
| 74 | Geodude | FR, LG | Yes | M02 | Walk Lv 7-9: Mt. Moon 1F; Walk Lv 9-10: Mt. Moon B2F |
| 75 | Graveler | FR, LG | Yes | M09 | Rock Smash Lv 25-40: Rock Tunnel B1F, Mt. Ember Summit Path 2F; Rock Smash Lv 25-40: Mt. Ember Exterior (Strength from Kindle Road); Rock Smash Lv 25-40: One Island: Kindle Road (Surf) |
| 77 | Ponyta | FR, LG | Yes | M09 | Walk Lv 30-36: Mt. Ember Exterior (Strength from Kindle Road); Walk Lv 31-34: One Island: Kindle Road (Surf) |
| 78 | Rapidash | FR, LG | Yes | M09 | Walk Lv 39-42: Mt. Ember Exterior (Strength from Kindle Road); Walk Lv 37-40: One Island: Kindle Road (Surf) |
| 79 | Slowpoke | LG | **No** | — | See Missing from EarthBrown |
| 80 | Slowbro | LG | **No** | — | See Missing from EarthBrown |
| 81 | Magnemite | FR, LG | Yes | M07 | Walk Lv 22-25: Power Plant |
| 82 | Magneton | FR, LG | Yes | M07 | Walk Lv 31-34: Power Plant |
| 84 | Doduo | FR, LG | Yes | M04 | Walk Lv 18-22: Route 16 (Cut; grass east of Snorlax) |
| 86 | Seel | FR, LG | Yes | M07 | Walk Lv 28: Seafoam Islands B1F; Walk Lv 30-32: Seafoam Islands B2F/B3F; Walk Lv 30-34: Seafoam Islands B4F; Surf Lv 25-35: Seafoam Islands B3F/B4F |
| 87 | Dewgong | FR, LG | Yes | M07 | Walk Lv 32-34: Seafoam Islands B3F; Walk Lv 34-36: Seafoam Islands B4F; Surf Lv 35-40: Seafoam Islands B3F/B4F |
| 88 | Grimer | FR, LG | Yes | M06 | Super Rod Lv 30-40: Celadon City |
| 89 | Muk | LG | **No** | — | See Missing from EarthBrown |
| 90 | Shellder | FR | Yes | M06 | Super Rod Lv 15-25: Pallet Town, Vermilion City |
| 92 | Gastly | FR, LG | Yes | M05 | Walk Lv 13-19: Pokémon Tower 3F/4F/5F; Walk Lv 14-19: Pokémon Tower 6F; Walk Lv 15-19: Pokémon Tower 7F |
| 93 | Haunter | FR, LG | Yes | M05 | Walk Lv 20: Pokémon Tower 3F/4F/5F; Walk Lv 21-23: Pokémon Tower 6F; Walk Lv 23-25: Pokémon Tower 7F |
| 95 | Onix | FR, LG | Yes | M04 | Walk Lv 13-15: Rock Tunnel 1F; Walk Lv 13-17: Rock Tunnel B1F |
| 96 | Drowzee | FR, LG | Yes | M03 | Walk Lv 11-15: Route 11 |
| 97 | Hypno | FR, LG | Yes | M09 | Walk Lv 37-40: Three Island: Berry Forest |
| 98 | Krabby | FR, LG | Yes | M06 | Good Rod Lv 5-15: Route 4, Route 10, Route 11, Route 12, Route 13, Route 19, Route 24, Pallet Town, Cerulean City, Vermilion City |
| 99 | Kingler | LG | **No** | — | See Missing from EarthBrown |
| 100 | Voltorb | FR, LG | Yes | M04 | Walk Lv 14-17: Route 10 |
| 101 | Electrode | FR, LG | Yes | M14 | Walk Lv 58: Cerulean Cave 1F; Walk Lv 61: Cerulean Cave 2F; Walk Lv 64: Cerulean Cave B1F |
| 102 | Exeggcute | FR, LG | Yes | M06 | Walk Lv 24-25: Safari Zone Center (Safari Zone fee); Walk Lv 23-25: Safari Zone East (Safari Zone fee); Walk Lv 25-27: Safari Zone North, Safari Zone West (Safari Zone fee) |
| 104 | Cubone | FR, LG | Yes | M05 | Walk Lv 15-17: Pokémon Tower 3F/4F/5F; Walk Lv 17-19: Pokémon Tower 6F/7F |
| 105 | Marowak | FR, LG | Yes | M10 | Walk Lv 44-46: Victory Road 1F/3F (Strength); Walk Lv 46-48: Victory Road 2F (Strength) |
| 109 | Koffing | FR, LG | Yes | M07 | Walk Lv 28-30: Pokémon Mansion 1F/2F/3F/B1F; Surf Lv 30-40: Celadon City |
| 110 | Weezing | FR | Yes | M07 | Walk Lv 32: Pokémon Mansion 1F/2F/3F; Walk Lv 34: Pokémon Mansion B1F |
| 111 | Rhyhorn | FR, LG | Yes | M06 | Walk Lv 25: Safari Zone Center (Safari Zone fee); Walk Lv 26: Safari Zone North (Safari Zone fee) |
| 113 | Chansey | FR, LG | Yes | M06 | Walk Lv 23: Safari Zone Center (Safari Zone fee); Walk Lv 26: Safari Zone North (Safari Zone fee) |
| 114 | Tangela | FR, LG | Yes | M07 | Walk Lv 17-28: Route 21 North |
| 115 | Kangaskhan | FR, LG | Yes | M06 | Walk Lv 25: Safari Zone East (Safari Zone fee); Walk Lv 28: Safari Zone West (Safari Zone fee) |
| 116 | Horsea | FR, LG | Yes | M06 | Good Rod Lv 5-15: Route 4, Route 10, Route 11, Route 12, Route 13, Route 19, Route 24, Pallet Town, Cerulean City, Vermilion City; Super Rod Lv 15-35: Route 4, Route 10, Route 11, Route 12, Route 13, Route 24, Cerulean City, Vermilion City; Super Rod Lv 15-25: Route 19, Pallet Town |
| 117 | Seadra | FR | Yes | M06 | Super Rod Lv 25-35: Route 19, Pallet Town |
| 118 | Goldeen | FR, LG | Yes | M06 | Good Rod Lv 5-15: Safari Zone Center, Safari Zone East, Safari Zone North, Safari Zone West (Safari Zone fee); Good Rod Lv 5-15: Route 6, Route 22, Route 25, Viridian City, Fuchsia City; Super Rod Lv 15-25: Safari Zone Center, Safari Zone East, Safari Zone North, Safari Zone West (Safari Zone fee); Super Rod Lv 15-25: Fuchsia City |
| 119 | Seaking | FR, LG | Yes | M06 | Super Rod Lv 20-30: Safari Zone Center, Safari Zone East, Safari Zone North, Safari Zone West (Safari Zone fee); Super Rod Lv 20-30: Fuchsia City |
| 120 | Staryu | LG | **No** | — | See Missing from EarthBrown |
| 123 | Scyther | FR | Yes | M06 | Walk Lv 23: Safari Zone Center (Safari Zone fee); Walk Lv 28: Safari Zone East (Safari Zone fee) |
| 125 | Electabuzz | FR | Yes | M07 | Walk Lv 32-35: Power Plant |
| 126 | Magmar | LG | **No** | — | See Missing from EarthBrown |
| 127 | Pinsir | LG | **No** | — | See Missing from EarthBrown |
| 128 | Tauros | FR, LG | Yes | M06 | Walk Lv 28: Safari Zone North (Safari Zone fee); Walk Lv 25: Safari Zone West (Safari Zone fee) |
| 129 | Magikarp | FR, LG | Yes | M03 | Old Rod Lv 5: S.S. Anne Exterior (before the ship leaves); Old Rod Lv 5: Route 4, Route 6, Route 11, Route 22, Route 24, Route 25, Viridian City, Cerulean City, Vermilion City; Old Rod Lv 5-10: Pallet Town |
| 130 | Gyarados | FR, LG | Yes | M06 | Super Rod Lv 15-25: Route 4, Route 6, Route 10, Route 11, Route 12, Route 13, Route 19, Route 22, Route 24, Route 25, Pallet Town, Viridian City, Cerulean City, Vermilion City, Fuchsia City |
| 131 | Lapras | FR, LG | Yes | M12 | Surf Lv 30-45: Four Island: Icefall Cave Back |
| 132 | Ditto | FR, LG | Yes | M06 | Walk Lv 25: Route 13, Route 15; Walk Lv 23: Route 14 |
| 147 | Dratini | FR, LG | Yes | M06 | Super Rod Lv 15-25: Safari Zone Center, Safari Zone East, Safari Zone North, Safari Zone West (Safari Zone fee) |
| 148 | Dragonair | FR, LG | Yes | M06 | Super Rod Lv 25-35: Safari Zone Center, Safari Zone East, Safari Zone North, Safari Zone West (Safari Zone fee) |
| 161 | Sentret | FR, LG | Yes | M12 | Walk Lv 10-15: Five Island: Meadow, Six Island: Water Path, Seven Island: Sevault Canyon Entrance |
| 165 | Ledyba | FR, LG | Yes | M12 | Walk Lv 9-14: Six Island: Pattern Bush |
| 167 | Spinarak | FR, LG | Yes | M12 | Walk Lv 9-14: Six Island: Pattern Bush |
| 177 | Natu | FR, LG | Yes | M12 | Walk Lv 15-20: Six Island: Ruin Valley |
| 179 | Mareep | Event only (FR, LG) | Yes | M12 | Walk Lv 7: Six Island: Altering Cave (Surf via Pattern Bush) |
| 183 | Marill | LG | **No** | — | See Missing from EarthBrown |
| 187 | Hoppip | FR, LG | Yes | M12 | Walk Lv 10-15: Five Island: Meadow; Walk Lv 6-16: Five Island: Memorial Pillar; Surf Lv 5-15: Five Island: Resort Gorgeous, Five Island: Water Labyrinth, Five Island: Meadow, Five Island: Memorial Pillar, Five Island |
| 190 | Aipom | Event only (FR, LG) | Yes | M12 | Walk Lv 22: Six Island: Altering Cave (Surf via Pattern Bush) |
| 193 | Yanma | FR, LG | Yes | M12 | Walk Lv 18: Six Island: Ruin Valley |
| 194 | Wooper | FR | Yes | M12 | Walk Lv 15: Six Island: Ruin Valley; Surf Lv 5-15: Four Island: Icefall Cave Entrance; Surf Lv 5-25: Six Island: Ruin Valley, Four Island |
| 198 | Murkrow | FR | Yes | M12 | Walk Lv 22: Five Island: Lost Cave Rooms 1-10; Walk Lv 15-22: Five Island: Lost Cave Rooms 11-14 |
| 200 | Misdreavus | LG | **No** | — | See Missing from EarthBrown |
| 201 | Unown | FR, LG | Yes | M13 | Walk Lv 25: Seven Island: Tanoby Ruins, 7 chambers |
| 202 | Wobbuffet | FR, LG | Yes | M12 | Walk Lv 25: Six Island: Ruin Valley |
| 204 | Pineco | Event only (FR, LG) | Yes | M12 | Walk Lv 25: Six Island: Altering Cave (Surf via Pattern Bush) |
| 206 | Dunsparce | FR, LG | Yes | M11 | Walk Lv 5-35: Three Island: Port (via Dunsparce Tunnel) |
| 211 | Qwilfish | FR | Yes | M12 | Super Rod Lv 15-25: Five Island: Resort Gorgeous, Five Island: Water Labyrinth, Five Island: Meadow, Five Island: Memorial Pillar, Six Island: Outcast Island, Six Island: Green Path, Six Island: Water Path, Seven Island: Trainer Tower, Seven Island: Tanoby Ruins |
| 213 | Shuckle | Event only (FR, LG) | Yes | M12 | Walk Lv 24: Six Island: Altering Cave (Surf via Pattern Bush) |
| 214 | Heracross | FR, LG | Yes | M12 | Walk Lv 15-30: Six Island: Pattern Bush |
| 215 | Sneasel | LG | **No** | — | See Missing from EarthBrown |
| 216 | Teddiursa | Event only (FR, LG) | Yes | M12 | Walk Lv 26: Six Island: Altering Cave (Surf via Pattern Bush) |
| 218 | Slugma | FR, LG | Yes | M11 | Walk Lv 24-30: Mt. Ember Ruby Path B1F, B2F Stairs; Walk Lv 22-32: Mt. Ember Ruby Path B2F, B1F Stairs; Walk Lv 18-36: Mt. Ember Ruby Path B3F; Rock Smash Lv 15-35: Mt. Ember Ruby Path B3F |
| 219 | Magcargo | FR, LG | Yes | M11 | Rock Smash Lv 25-45: Mt. Ember Ruby Path B3F |
| 220 | Swinub | FR, LG | Yes | M12 | Walk Lv 23-31: Four Island: Icefall Cave 1F/B1F |
| 223 | Remoraid | LG | **No** | — | See Missing from EarthBrown |
| 225 | Delibird | FR | Yes | M12 | Walk Lv 30: Four Island: Icefall Cave 1F/B1F |
| 226 | Mantine | LG | **No** | — | See Missing from EarthBrown |
| 227 | Skarmory | FR | Yes | M12 | Walk Lv 30: Seven Island: Sevault Canyon |
| 228 | Houndour | Event only (FR, LG) | Yes | M12 | Walk Lv 14: Six Island: Altering Cave (Surf via Pattern Bush) |
| 231 | Phanpy | FR, LG | Yes | M12 | Walk Lv 10-15: Seven Island: Sevault Canyon Entrance; Walk Lv 15: Seven Island: Sevault Canyon |
| 234 | Stantler | Event only (FR, LG) | Yes | M12 | Walk Lv 20-28: Six Island: Altering Cave (Surf via Pattern Bush) |
| 235 | Smeargle | Event only (FR, LG) | Yes | M12 | Walk Lv 20-26: Six Island: Altering Cave (Surf via Pattern Bush) |
| 246 | Larvitar | FR, LG | Yes | M12 | Walk Lv 15-20: Seven Island: Sevault Canyon |

<!-- END GENERATED -->
