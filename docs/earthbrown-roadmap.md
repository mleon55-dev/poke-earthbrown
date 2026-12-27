# Pokémon EarthBrown roadmap

EarthBrown is a single-cartridge GBA game built on the existing FireRed and LeafGreen project. The release goal is a repaired Kanto campaign, the wild encounters from both versions, and a substantial Johto postgame reached aboard the S.S. Anne. The Seagallop Ferries retain their Sevii Islands service. Starter, fossil, and gift choices still matter when you make them. The same save gives you a way to obtain the alternatives later.

## Build and cartridge target

Use **English FireRed 1.1** as the proposed base. Establish a reproducible `firered_rev1` build, then give EarthBrown its own build target and ROM filename. Use FireRed 1.1 as the comparison baseline for game behavior and save handling. `make earthbrown` builds FireRed 1.1 with `EARTHBROWN` defined and writes `pokeearthbrown.gba`; EarthBrown-only changes go behind that define. It enables the Roaming Roar and IV fixes (the global `BUGFIX` stays off). The following size and byte-difference measurements describe the initial Roar-only build. As of 2026-12-26 it builds (15,403,808 bytes linked, padded to 16 MiB) and differs from `firered_rev1` by 8 bytes, all in that check. `compare_firered` and `compare_firered_rev1` pass. `python tests/roamer/run.py` passes in mGBA 0.11.0 for both `firered_rev1` (control) and EarthBrown: Roar, player escape, roamer flee, capture and defeat, each followed by a save and a reload in a new emulator process. Test state is created by script; the draw outcome, a normal playthrough and real hardware are untested. The existing modern build enables both `BUGFIX` and `UBFIX`, so record the changes those flags introduce if EarthBrown uses that compiler. [Build targets](../Makefile#L229) · [Build flags](../include/config.h#L65)

The retail English FireRed 1.1 ROM image is **16 MiB**. The roughly 11 MiB figure could refer to content before padding. Measure linked content in the current build as features are added. The GBA exposes up to **32 MiB** of Game Pak ROM, and the project's linker scripts already specify that limit. Record both the linked ROM footprint and final `.gba` size after each milestone. Use **28 MiB** as a provisional content target to leave 4 MiB for late additions and alignment. Track work RAM and heap usage independently during map loads, battles, and menu transitions. [FireRed 1.1 ROM catalog](https://data.spludlow.co.uk/no-intro/no-intro/Nintendo%20-%20Game%20Boy%20Advance/Pokemon%20-%20FireRed%20Version%20%28USA%2C%20Europe%29%20%28Rev%201%29) · [GBATEK memory map](https://problemkaputt.de/gbatek.htm#gbamemorymap) · [GBA linker script](../ld_script.ld#L4)

Preserve the **128 KiB Flash save format**, retail Generation III link compatibility, and one-way migration into the five Generation IV DS games through Pal Park. These requirements apply to every milestone. Allocate and audit EarthBrown flags, map IDs, and save fields before building out the region. Test the intended cartridge early with a stock link partner and a complete Pal Park migration, including reloading the GBA save after the DS writes to it. Whole-save imports from vanilla FireRed are a separate feature. [Compatibility requirements and test matrix](earthbrown-compatibility.md)

## Milestone 1 — Repair the base game

Track individual fixes and verification in the [bug-fix checklist](bug-fix-checklist.md).

| Priority | Work | Completion check |
| --- | --- | --- |
| Release blocker | Fix Roaming Roar with explicit battle outcomes. Read the complete IV value when creating a roaming encounter and set its saved status at the correct width. | Ordinary fleeing, Roar, forced escape, and loss leave a roamer available. Capture, knockout, and simultaneous knockout have distinct outcomes. The roamer keeps its identity, six IVs, HP, and status across encounters and reloads. |
| Release blocker | Keep Mail and held-item state consistent in battle. Validate Mail indices and records before using them. | Normal giving, removal, storage, and trading work. Invalid records fail safely and leave PC boxes intact. |
| Release blocker | Release the PC menu window on dismissal and free the party reorder animation buffers. | Repeated PC openings and party swaps on a single session leave the window count and heap usage stable. |
| Playability | Fix the evolution move-learning blackout. Investigate Icefall Cave's cracked-ice interruptions and the Four Island Day Care fence trap, then patch the cases reproduced on the baseline. | The move prompt remains visible after conflicting input. Icefall and the Day Care remain navigable after encounters, egg events, revisits, and reloads. |
| Battle correctness | Fix late Ability cures, multistrike status leakage, disobedience retaining a move's side effect, lingering Lightning Rod, and stale Special Defense after a double-battle level-up. | Test lead, switch, faint replacement, and Trace paths. Verify that the correct battler receives secondary effects and that an empty slot cannot redirect attacks. |
| Follow-up | Correct fishing-area lookup bounds and the confirmed Foresight, Facade, and weather AI checks. Give Nugget Bridge a one-time reward flag independent of the battle result. | Pokédex areas match encounter data. Trainer decisions use the intended battler and weather. A loss still allows a Rocket rematch. |

Roamer status (2026-12-26): the Roaming Roar and IV loading fixes pass the mGBA harness in `tests/roamer` against stock FireRed 1.1. The status-width fix is still open. Hardware checks are pending.

Recheck each fix against the baseline with a regression save or focused scenario. Apply fixes that change battle outcomes or RNG consumption to local battles and preserve retail behavior for those paths in link battles. Run Kanto through the Hall of Fame and finish Celio's Network Machine quest before treating the core build as ready for region work. [Battle outcome handling](../src/battle_main.c#L3927) · [IV loading](../src/pokemon.c#L3655) · [PC menu cleanup](../src/pokemon_storage_system_menu.c#L281) · [Party reorder cleanup](../src/party_menu.c#L3291)

## Milestone 2 — Merge encounters and preserve player choices

Merge the FireRed and LeafGreen wild data into one authored encounter set. The current tables list **130 distinct species in total** across walking, surfing, fishing, and Rock Smash. Use that union as the starting coverage target, then verify that each species has a reachable encounter with the correct progression requirements. Place exclusives in familiar habitats and adjust individual slot weights so pairs such as Growlithe and Vulpix have practical catch rates. Review rod tiers, Safari Zone encounters, and the special Unown chamber logic as part of the merge. Generate a checklist with the earliest accessible location and method for every species. [Encounter tables](../src/data/wild_encounters.json) · [Encounter slot limits](../include/wild_encounter.h#L6) · [Unown slots](../src/wild_encounter.c#L49)

| Original choice or dependency | Proposed EarthBrown path |
| --- | --- |
| **Bulbasaur, Charmander, or Squirtle** | Keep Oak's opening choice and the rival's corresponding starter. Unlock the other two through separate postgame rewards available on the same save. |
| **Helix Fossil or Dome Fossil** | Keep the Mt. Moon choice. Put the unchosen fossil in a guaranteed postgame excavation reward. Keep Aerodactyl's separate Old Amber route. |
| **Hitmonlee or Hitmonchan** | Keep the Fighting Dojo choice. Breeding with Ditto gives Tyrogue, which can evolve into either fighter or Hitmontop. Add an in-game hint about its Attack and Defense requirements. |
| **Eevee** | Keep the Celadon gift and use breeding for additional Eevee. Add two clearly signposted friendship evolution methods for Espeon and Umbreon that work without a real-time clock. |
| **Chikorita, Cyndaquil, and Totodile** | Offer a choice as a Johto milestone reward. Make the remaining two available through later challenges. |
| **Trade evolutions** | Add an in-game evolution service as a quality-of-life milestone. Retain the held-item requirements for evolutions such as Scizor and Kingdra. Audit the availability of the required items. |
| **Roaming beasts** | Obtain all three through the Johto quest. Let the Kanto starter influence the first clue or sighting. |

For the first release, target all Pokémon already obtainable across the two GBA versions through ordinary play, alongside the Johto roster selected for the expansion. Track Ho-Oh, Lugia, and event-only mythicals explicitly in the availability checklist. If a legendary already has a reachable encounter, give it one canonical capture record so new quests cannot create accidental duplicates. Full National Pokédex completion is a separate scope decision. [Original FRLG gifts and choices](https://bulbapedia.bulbagarden.net/wiki/List_of_in-game_event_Pok%C3%A9mon_(FireRed_and_LeafGreen))

## Milestone 3 — Make a small Johto chapter playable

**Use the two decompilations as design references.** Crystal provides examples of compact route design, quest flags, and an encounter roster that works with a handheld game's constraints. HeartGold and SoulSilver provide examples of quest sequencing, optional detours, telegraphed legendary encounters, and retries. Build the EarthBrown chapter in the existing GBA engine with original maps, dialogue, visuals, and encounters. The reference projects target Game Boy Color and Nintendo DS respectively. [pret/pokecrystal](https://github.com/pret/pokecrystal) · [pret/pokeheartgold](https://github.com/pret/pokeheartgold)

1. **Unlock S.S. Anne travel.** After the Hall of Fame and Celio's Network Machine quest, open a Johto sailing from Vermilion City and a return service. Preserve the original S.S. Anne departure event. The Seagallop Ferries continue serving the Sevii Islands from Vermilion and island harbors using the existing passes. Keep Johto out of the Seagallop destination menu. Use EarthBrown-specific flags for travel and quests. The existing Celio completion script starts the Kanto roamer, making it the integration point for the new beasts quest. [Vermilion travel scripts](../data/maps/VermilionCity/scripts.inc#L49) · [Seagallop routes](../data/scripts/seagallop.inc#L130) · [Celio completion script](../data/maps/OneIsland_PokemonCenter_1F/scripts.inc#L276)
2. **Build one complete trip.** Create a port, a town hub with healing and storage access, two connected routes, one optional dungeon, and one boss. Let the player return to Kanto or the Sevii Islands and resume the same quest later. Give the chapter one new catch from start to finish with Pokédex location support.
3. **Test the transitions before expanding.** Check ferry use, Fly and escape destinations, whiteout respawns, collision, footsteps and map events, storage, save/reload on either side of the ferry, and re-entry after the boss. Play it with both an ordinary Hall of Fame party and a stronger team that spent time in the Sevii Islands.

**Completion check** — A player can unlock the trip, finish the chapter, save on either side, and return in both directions using the same cartridge. The build has measured ROM and working-memory usage before additional routes are commissioned.

## Milestone 4 — Expand the postgame and add the legendary beasts

Extend the prototype into a regional campaign with distinct route habitats, towns, optional dungeons, and a final challenge. A first design pass can use four major challenges with optional branches for rare Pokémon, the additional starters, and other rewards. Set trainer levels from playthroughs of the Kanto and Sevii content. Aim for a visible difficulty curve from the ferry arrival to the final challenge, with useful wild catches at each stage.

### How HeartGold and SoulSilver handle the beasts

In both games, all three flee from the basement of **Burned Tower in Ecruteak City**. **Raikou and Entei** then roam Johto at level 40. The Pokégear map helps track them. **Suicune** is a scripted pursuit. It appears in Cianwood City, on Route 42, at Vermilion Port, and on Route 14 before a fixed level 40 battle on **Route 25** after defeating Misty. If you miss that capture, clearing the Pokémon League again makes Suicune available at Burned Tower. Defeated Raikou and Entei can also return there after another League clear and resume roaming when approached. [Legendary encounters](https://bulbapedia.bulbagarden.net/wiki/List_of_in-game_event_Pok%C3%A9mon_(HeartGold_and_SoulSilver)#Legendary_beasts) · [Suicune's route](https://bulbapedia.bulbagarden.net/wiki/Suicune_(Pok%C3%A9mon)#In_the_core_series_games) · [Raikou and Entei retries](https://bulbapedia.bulbagarden.net/wiki/Walkthrough:Pok%C3%A9mon_HeartGold_and_SoulSilver/Part_30)

### EarthBrown proposal

- **Raikou and Entei** get separate tracked hunts. Start with **one active roamer at a time** to fit FireRed's existing single-roamer save model. The player can select which hunt to pursue at a hub. Persist each beast's identity, IVs, HP, status, progress, and capture outcome so switching hunts preserves earlier work. Revisit simultaneous roaming after the save budget and tracking UI are proven. [Existing roamer storage](../include/global.h#L417)
- **Suicune** gets a short sighting quest through original EarthBrown locations and a stationary finale. Set the levels of all three beasts to match EarthBrown's postgame curve. Keep the starter link as a first clue or sighting, with all three quests available regardless of the starter.
- **Retry rules** are visible in-game. Flees and whiteouts keep hunts available immediately. A knockout makes that beast available again after a repeatable regional challenge. A capture ends its quest. Test reload, rematch, and hunt switching in every state. Verify that the Celio unlock and Johto quest cannot create two copies of the same encounter.

## Milestone 5 — Quality-of-life pass and cartridge release

Enable access to the existing event islands in the GBA build. The Switch target already awards the Mystic and Aurora Tickets in `EnterHallOfFame`; the GBA targets exclude that block. Adapt the award logic for EarthBrown, checking each ticket and its destination flag independently. Handle a full Bag and provide a retry at a reachable NPC. Verify Vermilion ferry access to Navel Rock for Ho-Oh and Lugia and Birth Island for Deoxys. Preserve capture state across trips. Faraway Island and Mew would need a separate map, ticket, and quest design if included. [Hall of Fame ticket code](../src/post_battle_event_funcs.c#L51) · [Vermilion ferry scripts](../data/maps/VermilionCity/scripts.inc#L56) · [Switch ticket behavior](https://www.serebii.net/fireredleafgreen/nintendoswitch.shtml)

Prioritize navigation and collection features that support the expanded game. A short list is better encounter-area hints, readable quest status, faster repeat dialogue, and a reliable return to Kanto or the Sevii Islands. Treat options such as reusable TMs and faster traversal as separate design decisions because they change progression and rewards.

Release when these checks pass on the intended hardware and in an emulator:

- A fresh save can clear Kanto, finish the Sevii objective, travel to Johto, finish the expansion, and return.
- All three Kanto and Johto starter choices, both fossils, both Dojo rewards, and all three beasts have documented routes on one save. Every species on the release availability list has a reachable acquisition method.
- Save, power off, and reload with the player in each region. Check party, boxes, items, badges, quest state, and roamer state. Verify the previous save survives an interrupted save on a disposable test file.
- Verify the ROM stays within the board's capacity and the GBA's 32 MiB window. Repeat representative map transitions, menu operations, and battles on hardware.
- Pass the [retail link and Pal Park test matrix](earthbrown-compatibility.md#hardware-test-matrix), including a trade and a migration of Pokémon caught in Johto. Confirm the save preserves Johto quest and roamer progress after the DS rewrites it.
- Produce a versioned `earthbrown.gba`, build instructions, a checksum, and a short release note describing the supported save version and hardware tested.

The first playable deliverable is **repaired Kanto with the combined wild encounters, plus one returnable Johto chapter**. That build proves the save, travel, capture, and hardware foundations before the rest of the region depends on them.
