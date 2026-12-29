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
| Follow-up | Correct fishing-area lookup bounds and the confirmed Foresight, Facade, and weather AI checks. | Pokédex areas match encounter data. Trainer decisions use the intended battler and weather. |

**Preserved behavior:** Keep the original Nugget Bridge repeatable Nugget exploit. Losing to the Rocket and returning should allow another Nugget; include a regression when editing the bridge script.

Roamer status (2026-12-26): the Roaming Roar and IV loading fixes pass the mGBA harness in `tests/roamer` against stock FireRed 1.1. The status-width fix is still open. Hardware checks are pending.

The Mail fix passed review. Fresh mGBA checks verified incoming Mail validation and Mail repair after loading the older slot of a save with one damaged slot. Physical cartridge, link play, and Pal Park checks are on the [compatibility to-do list](bug-fix-checklist.md#mail-and-roamer-compatibility-testing).

Recheck each fix against the baseline with a regression save or focused scenario. Apply fixes that change battle outcomes or RNG consumption to local battles and preserve retail behavior for those paths in link battles. Run Kanto through the Hall of Fame and finish Celio's Network Machine quest before treating the core build as ready for region work. [Battle outcome handling](../src/battle_main.c#L3927) · [IV loading](../src/pokemon.c#L3655) · [PC menu cleanup](../src/pokemon_storage_system_menu.c#L281) · [Party reorder cleanup](../src/party_menu.c#L3291)

## Milestone 2 — Merge encounters and preserve player choices

Merge the FireRed and LeafGreen wild data into one authored encounter set. The current tables list **130 distinct species in total** across walking, surfing, fishing, and Rock Smash. Use that union as the starting coverage target, then verify that each species has a reachable encounter with the correct progression requirements. Place exclusives in familiar habitats and adjust individual slot weights so pairs such as Growlithe and Vulpix have practical catch rates. Review rod tiers, Safari Zone encounters, and the special Unown chamber logic as part of the merge. Generate a checklist with the earliest accessible location and method for every species. The [encounter audit](earthbrown-encounter-audit.md) records that baseline as of 2026-12-27: 130 counts table data, including eight species from undistributed Altering Cave sets; normal offline play offers 122 across both versions and 113 in EarthBrown. The [merge plan](earthbrown-encounter-merge-plan.md) proposes a place for each of the 17 missing species. All three batches are implemented: Sandshrew, Bellsprout and Vulpix; then Sandslash, Weepinbell, Slowpoke, Slowbro, Magmar, Pinsir, Misdreavus, Sneasel and Muk; then Staryu, Marill, Remoraid, Mantine and Kingler through Surf and the Super Rod. EarthBrown now offers 130. `tests/encountermerge` covers them in mGBA; hardware, link and Pal Park checks remain. [Encounter tables](../src/data/wild_encounters.json) · [Encounter slot limits](../include/wild_encounter.h#L6) · [Unown slots](../src/wild_encounter.c#L49)

| Original choice or dependency | Proposed EarthBrown path |
| --- | --- |
| **Bulbasaur, Charmander, or Squirtle** | Keep Oak's opening choice and the rival's corresponding starter. **Implemented:** the [Kanto starter research quest](#kanto-starter-research-quest) gives the other two after the League at 150 caught species. |
| **Helix Fossil or Dome Fossil** | Keep the Mt. Moon choice. **Implemented:** the [unchosen fossil excavation](#unchosen-fossil-excavation) gives the other one after the League. Aerodactyl keeps its separate Old Amber route. |
| **Hitmonlee or Hitmonchan** | Keep the Fighting Dojo choice. Breeding with Ditto gives Tyrogue, which can evolve into either fighter or Hitmontop. The hint is in place; see [Fighting Dojo breeding hint](#fighting-dojo-breeding-hint). |
| **Eevee** | Keep the Celadon gift and use breeding for additional Eevee. **Implemented:** at 220 friendship, leveling up from 05:00 to 19:59 evolves Eevee into Espeon, and from 20:00 to 04:59 into Umbreon. Neither happens until the bedroom clock is set, and FireRed's National Pokédex requirement still applies. Both the cartridge RTC and the software fallback work. See [Eevee's evolutions](earthbrown-clock.md#eevees-evolutions). |
| **Chikorita, Cyndaquil, and Totodile** | Offer a choice as a Johto milestone reward. Make the remaining two available through later challenges. |
| **Trade evolutions** | Add an in-game evolution service as a quality-of-life milestone. Retain the held-item requirements for evolutions such as Scizor and Kingdra. Audit the availability of the required items. |
| **Roaming beasts** | Obtain all three through the Johto quest. Let the Kanto starter influence the first clue or sighting. |

For the first release, target all Pokémon already obtainable across the two GBA versions through ordinary play, alongside the Johto roster selected for the expansion. Track Ho-Oh, Lugia, and event-only mythicals explicitly in the availability checklist. If a legendary already has a reachable encounter, give it one canonical capture record so new quests cannot create accidental duplicates. Full National Pokédex completion is a separate scope decision. [Original FRLG gifts and choices](https://bulbapedia.bulbagarden.net/wiki/List_of_in-game_event_Pok%C3%A9mon_(FireRed_and_LeafGreen))

### Kanto starter research quest

Implemented on 2026-12-28, in EarthBrown builds only.

1. **Aide.** After the first League clear, a research aide on the ground floor of Fuchsia City's east gatehouse (Route 15 west entrance, tile 4,4) offers a chance to assist Professor Oak. The requirement is **150 distinct species registered as caught** in the National Pokédex. Below that, the aide states the current count and the requirement. Seen-only entries and repeat catches do not count. [Aide script](../data/maps/Route15_WestEntrance_1F/scripts.inc)
2. **Letter.** At 150 the aide hands over the Letter of Recommendation (Key Items, shown as `REC. LETTER`). Issuance is recorded only once the letter is in the Bag, so a full pocket can be retried.
3. **Oak.** Professor Oak, in his lab in Pallet Town, takes the letter and offers the two unchosen starters at level 5 as separate one-time gifts, in either order. The saved opening choice decides which two, so an evolved or released original makes no difference. A gift counts as claimed once it reaches the party or a PC box. Declining it or having no room leaves it available. Oak says a completion line once, after the second gift, and then returns to the usual conversation. [Oak script](../data/maps/PalletTown_ProfessorOaksLab/scripts.inc)

Flag and item allocations are in the [compatibility document](earthbrown-compatibility.md).

**Route to 150 on one save.** For each opening choice, `python tests/starterresearch/reachability.py` counts 157 species without trading or Johto, before either of Oak's gifts, a margin of 7:

1. Clear the League, then obtain the National Pokédex and access to the later Sevii Islands.
2. Catch the 130 wild species in the merged encounter tables.
3. Keep the chosen starter and evolve it twice.
4. Evolve by level: Butterfree, Beedrill, Pidgeot, Dodrio, Rhydon, Dragonite, Furret, Ledian, Ariados, Xatu, Flaaffy, Ampharos, Azumarill, Skiploom, Jumpluff, Quagsire, Forretress, Ursaring, Piloswine, Octillery, Houndoom, Donphan, Pupitar and Tyranitar.

Other gifts, fossils, the Dojo choice, static legendaries, trades, evolution stones, friendship and breeding are left out of the count. The count comes from source data and has not been played through.

**Test results (2026-12-28).** `python tests/starterresearch/run.py` passed all 24 jobs (601 checks) in mGBA 0.11.0 for all three opening choices, including both claim orders, the 149/150 and pre-League gates, a full Bag, full party, and full party and PC, and save and reload at each stage. The opening choice and rival starter match stock FireRed 1.1 in all three cases. The test drives the opening and NPC conversations with button input, but sets up the rest by script: it warps between maps, reaches the League clear through the Hall of Fame room without battling the Elite Four, writes Pokédex entries directly, and fills or frees the Bag, party and PC in memory. Real hardware, link trades and Pal Park migration of the gift Pokémon are untested.

### Unchosen fossil excavation

Implemented on 2026-12-28, in EarthBrown builds only.

1. **Researcher.** A scientist in the main hall of the Pewter Museum, ground floor, tile 7,7: right of the Kabutops fossil case and left of the stairs. Enter by the front door and pay the usual ¥50 ticket; no Cut is needed. [Museum script](../data/maps/PewterCity_Museum_1F/scripts.inc)
2. **Gate.** The researcher needs the first League clear and a Mt. Moon choice, and says which is missing.
3. **Reward.** A follow-up dig at Mt. Moon turned up the other fossil: Dome for a player who chose Helix, Helix for one who chose Dome. It counts as claimed only once it is in the Bag, so a full Key Items pocket can be retried. It is given once.
4. **Revival.** The Cinnabar Lab revives it as usual, into level 5 Omanyte or Kabuto. The lab lists one Mt. Moon fossil at a time, Helix first, so a player holding both unrevived revives the Helix Fossil before the Dome Fossil. [Lab script](../data/maps/CinnabarIsland_PokemonLab_ExperimentRoom/scripts.inc)

**The original choice** is read from `FLAG_GOT_HELIX_FOSSIL` or `FLAG_GOT_DOME_FOSSIL`. Retail sets exactly one of them when the fossil is taken at Mt. Moon and never clears it, so it holds for existing saves after the fossil has left the Bag. The reward does not set the other one; it has its own flag, listed in the [compatibility document](earthbrown-compatibility.md). Fuchsia City's fossil display therefore still follows the original choice. The lab needed a change for this: retail stops serving fossils once the chosen Mt. Moon fossil and Old Amber are both revived, so EarthBrown waits for both Mt. Moon fossils after the reward is claimed.


**Test results (2026-12-28).** `python tests/fossilreward/run.py --prechange <earlier EarthBrown>` passed all 27 jobs (877 checks) in mGBA 0.11.0. It covers both choices: the pre-League and no-choice gates, a full Key Items pocket and retry, save and Continue before and after the claim and after revival, and revival into the right species. Older saves came from stock FireRed 1.1 (original fossil and Old Amber revived) and from EarthBrown built at commit `33e47df0a` (original fossil revived). The Old Amber pickup and Aerodactyl revival also matched on stock. The test drives the Miguel battle, the fossil choice, the walk from the Pewter Pokémon Center into the museum and the NPC conversations with button input, but warps between places, gives a level 100 Mewtwo, sets a Repel count, fills and empties Key Items by script, reaches the League clear through the Hall of Fame room without battling the Elite Four, and enters the Old Amber room without Cut. Real hardware, link trades and Pal Park migration of the revived Pokémon are untested.

EarthBrown still occupies 15,403,808 bytes linked (the graphics section sits at a fixed address) and pads to 16,777,216. Scripts and text grew by 840 bytes and map data by 24.

### Fighting Dojo breeding hint

Implemented on 2026-12-28, in EarthBrown builds only.

- [x] After either Dojo reward, the Karate Master adds a repeatable hint after the usual "stay and train" line: leave Hitmonlee or Hitmonchan with a Ditto at the Four Island Day Care, hatch Tyrogue, and level it to 20 or higher. Higher Attack gives Hitmonlee, higher Defense gives Hitmonchan, and equal stats give Hitmontop. The battle, the one-time choice, breeding, evolution and the save layout are unchanged. [Script](../data/maps/SaffronCity_Dojo/scripts.inc), [text](../data/maps/SaffronCity_Dojo/text.inc)

**The route on one save.** Ditto is in FireRed's wild tables (Routes 13 to 15 and 23 among others). The Route 5 Day Care holds one Pokémon, so breeding needs Four Island. That takes the League clear, the National Dex and Celio's Ruby errand for the Rainbow Pass. The National Dex it requires also allows the evolution into Hitmontop. The hint can be heard long before the Day Care is reachable. This gating comes from the scripts and was not played through.

**Test results (2026-12-28).** `make compare_firered_rev1` matched. `python tests/dojohint/run.py` passed all 12 jobs (227 checks) in mGBA 0.11.0. On a separate save per reward it beat the Karate Master, took the reward, heard the hint repeatedly and after Continue, and was refused the other ball. It then deposited the reward with a Ditto, collected the egg, hatched Tyrogue and evolved it at level 20 into each of the three forms; level 19 did not evolve. The battle, gift, conversations, deposit, egg, hatch, Rare Candy use and saves used button input. Fixtures: warps between places, a level 100 Mewtwo, the Ditto, the National Dex, the Four Island rival scene marked done, the Day Care step and hatch counters set one step short, and Tyrogue's IVs, EVs, level 18 experience and Rare Candies. Real hardware, link trades and Pal Park were not tested; the change adds only dialogue.

## Milestone 3 — Make a small Johto chapter playable

**Use the two decompilations as design references.** Crystal provides examples of compact route design, quest flags, and an encounter roster that works with a handheld game's constraints. HeartGold and SoulSilver provide examples of quest sequencing, optional detours, telegraphed legendary encounters, and retries. Build the EarthBrown chapter in the existing GBA engine with original maps, dialogue, visuals, and encounters. The reference projects target Game Boy Color and Nintendo DS respectively. [pret/pokecrystal](https://github.com/pret/pokecrystal) · [pret/pokeheartgold](https://github.com/pret/pokeheartgold)

1. **Unlock S.S. Anne travel.** Preserve the original S.S. Anne event and departure in Vermilion. After the Hall of Fame and Celio's Network Machine quest, bring the ship back for the Johto journey, with repeatable return crossings. Use Olivine Port as the proposed Johto terminal. The S.S. Anne has these two story appearances only; the S.S. Aqua handles the special Faraway Island expedition. The Seagallop Ferries continue serving the Sevii Islands from Vermilion and island harbors using the existing passes. Keep Johto out of the Seagallop destination menu. Use EarthBrown-specific flags for travel and quests. The existing Celio completion script starts the Kanto roamer, making it the integration point for the new beasts quest. [Vermilion travel scripts](../data/maps/VermilionCity/scripts.inc#L49) · [Seagallop routes](../data/scripts/seagallop.inc#L130) · [Celio completion script](../data/maps/OneIsland_PokemonCenter_1F/scripts.inc#L276) · [Olivine Port](https://bulbapedia.bulbagarden.net/wiki/Olivine_City)
2. **Build one complete trip.** Create a port, a town hub with healing and storage access, two connected routes, one optional dungeon, and one boss. Let the player return to Kanto or the Sevii Islands and resume the same quest later. Give the chapter one new catch from start to finish with Pokédex location support.
3. **Test the transitions before expanding.** Check ferry use, Fly and escape destinations, whiteout respawns, collision, footsteps and map events, storage, save/reload on either side of the ferry, and re-entry after the boss. Play it with both an ordinary Hall of Fame party and a stronger team that spent time in the Sevii Islands.

**Completion check** — A player can unlock the trip, finish the chapter, save on either side, and return in both directions using the same cartridge. The build has measured ROM and working-memory usage before additional routes are commissioned.

## Milestone 4 — Expand the postgame and add the legendary beasts

### Ho-Oh and Lugia in Johto

- [ ] Plan Ho-Oh at the top of Bell Tower in Ecruteak City and Lugia in the depths of Whirl Islands. Give each a quest and a retry path. EarthBrown should make both obtainable on one save.
- [ ] Keep the existing Navel Rock encounters and Mystic Ticket access available until both Johto encounters are implemented and tested. Then set `EARTHBROWN_MYSTIC_TICKET` to `0` in [include/constants/earthbrown.h](../include/constants/earthbrown.h), which stops the Mystic Ticket award and hides the outbound Navel Rock ferry while keeping the return trip. Remove the Navel Rock capture encounters and adjust ferry dialogue as needed. Keep Birth Island and the Aurora Ticket for Deoxys.
- [ ] Track each legendary's capture across both locations during the transition so existing saves cannot claim duplicates. Test saves with neither, either, or both already caught. [HeartGold and SoulSilver encounters](https://bulbapedia.bulbagarden.net/wiki/List_of_in-game_event_Pok%C3%A9mon_(HeartGold_and_SoulSilver))

Extend the prototype into a regional campaign with distinct route habitats, towns, optional dungeons, and a final challenge. A first design pass can use four major challenges with optional branches for rare Pokémon, the additional starters, and other rewards. Set trainer levels from playthroughs of the Kanto and Sevii content. Aim for a visible difficulty curve from the ferry arrival to the final challenge, with useful wild catches at each stage.

### Mt. Silver protagonist battle

- [ ] **Replace the planned Red encounter with a Gen II protagonist.** At the summit, let the player choose the male or female challenger. Use Ethan (the male protagonist) and Kris (the Crystal female protagonist) as the proposed Gen II identities. Lyra is the female protagonist in HeartGold and SoulSilver and can be considered if the design follows the remakes instead. Prepare distinct sprites, names and dialogue for both options. [Ethan](https://bulbapedia.bulbagarden.net/wiki/Ethan_(game)) · [Kris](https://bulbapedia.bulbagarden.net/wiki/Kris_(game))
- [ ] **Challenge both on separate visits.** Let the player challenge Ethan and Kris in either order, with one challenger per visit. Track each victory independently so the other challenge remains available after leaving and returning. Give both comparable difficulty and teams appropriate to the player's Johto progress. Allow a retry after a loss. Decide whether to offer rewards or rematches after both victories. Test both orders, re-entry and save/reload, and keep persistent victory flags within the audited save budget.

### Johto encounters and Vs. Seeker rematches

- [ ] **Enable the Vs. Seeker on eligible outdoor Johto routes.** Reuse FireRed's existing charging, range and trainer response behavior. Assign eligible trainers and rematch teams explicitly. Keep story bosses and one-time battles on their own scripts. Provide an NPC or scripted rematch option for eligible trainers in caves and other places where the device cannot be used.
- [ ] **Enable the Vs. Seeker inside the S.S. Anne.** Allow use in eligible ship interiors during both the original visit and the Johto service. Check range and trainer eligibility on the current map only. Keep the captain, story events and ship departure intact. Test recharge, rematches and save/reload on both visits.
- [ ] **Build stronger rematch teams.** Use progression gates to raise levels, evolve eligible Pokémon and add team members where appropriate. Scale toward the Johto finale and postgame challenges. Keep ordinary wild encounters varied, with evolved species in later habitats where they fit. Set levels through playtesting and avoid requiring excessive grinding.
- [ ] **Verify progression and saves.** Test the device in Kanto and Johto, including recharge, map changes, repeated rematches, team tiers and save/reload. Preserve retail link rules and keep any new persistent rematch state within audited save allocations. HeartGold and SoulSilver use the Pokégear for rematches; EarthBrown will extend the existing FireRed device. [Vs. Seeker](https://bulbapedia.bulbagarden.net/wiki/Versus_Seeker) · [Rematch systems](https://bulbapedia.bulbagarden.net/wiki/Rematch)

### How HeartGold and SoulSilver handle the beasts

In both games, all three flee from the basement of **Burned Tower in Ecruteak City**. **Raikou and Entei** then roam Johto at level 40. The Pokégear map helps track them. **Suicune** is a scripted pursuit. It appears in Cianwood City, on Route 42, at Vermilion Port, and on Route 14 before a fixed level 40 battle on **Route 25** after defeating Misty. If you miss that capture, clearing the Pokémon League again makes Suicune available at Burned Tower. Defeated Raikou and Entei can also return there after another League clear and resume roaming when approached. [Legendary encounters](https://bulbapedia.bulbagarden.net/wiki/List_of_in-game_event_Pok%C3%A9mon_(HeartGold_and_SoulSilver)#Legendary_beasts) · [Suicune's route](https://bulbapedia.bulbagarden.net/wiki/Suicune_(Pok%C3%A9mon)#In_the_core_series_games) · [Raikou and Entei retries](https://bulbapedia.bulbagarden.net/wiki/Walkthrough:Pok%C3%A9mon_HeartGold_and_SoulSilver/Part_30)

### EarthBrown proposal

- **Raikou and Entei** get separate tracked hunts. Start with **one active roamer at a time** to fit FireRed's existing single-roamer save model. The player can select which hunt to pursue at a hub. Persist each beast's identity, IVs, HP, status, progress, and capture outcome so switching hunts preserves earlier work. Revisit simultaneous roaming after the save budget and tracking UI are proven. [Existing roamer storage](../include/global.h#L417)
- **Suicune** gets a short sighting quest through original EarthBrown locations and a stationary finale. Set the levels of all three beasts to match EarthBrown's postgame curve. Keep the starter link as a first clue or sighting, with all three quests available regardless of the starter.
- **Retry rules** are visible in-game. Flees and whiteouts keep hunts available immediately. A knockout makes that beast available again after a repeatable regional challenge. A capture ends its quest. Test reload, rematch, and hunt switching in every state. Verify that the Celio unlock and Johto quest cannot create two copies of the same encounter.

### Jirachi at Mt. Moon

- [ ] **Postgame cave layout and encounters.** While the Jirachi event is active, replace ordinary cave encounters with Golbat, Graveler and Parasect, and make Clefairy a high-level encounter. Use an existing ladder to reach the second floor. Have a new cave opening suddenly appear there, leading to a separate room where Jirachi appears. Choose the opening's location and reveal sequence during map design. Close the entrance and restore normal encounters after the player resolves the event and exits Mt. Moon.

- [ ] **Plan a postgame Jirachi encounter.** After the first League clear, introduce unusual activity at Mt. Moon. Place one temporary warning NPC outside each main entrance. Both main entrances are on Route 4 in the FireRed map data. They describe strange activity and unusually strong wild Pokémon. Design a small meteorite or Moon Stone chamber and an interaction that leads to Jirachi. Preserve the fossil event and normal passage. [Route 4 warps](../data/maps/Route4/map.json#L124) · [Mt. Moon warps](../data/maps/MtMoon_1F/map.json#L215)
- [ ] **Change the cave while the event is active.** Give Mt. Moon a temporary, stronger encounter table with a sensible postgame level range and familiar cave species, including evolved forms where appropriate. Choose levels and rates through playtesting. Keep this table active until Jirachi is caught or knocked out, including after leaving and returning before the encounter.
- [ ] **Resolve and clean up the event.** Record capture or knockout as a permanent outcome. Keep the event active inside the cave until the player exits through either entrance. On exit, restore normal encounters and remove both warning NPCs. Fleeing or losing the battle leaves the encounter available. Persist the outcome and any pending cleanup across save/reload so neither a duplicate encounter nor a stuck event is possible.
- [ ] **Choose the unlock details.** A Moon Stone interaction or a short clue quest is a proposed trigger. Jirachi's seven-day awakening can inform the story. Consider an optional night-time presentation after the in-game clock is available. Avoid a real-world date requirement unless a reliable clock fallback is designed. Set the encounter level, exact trigger, and dialogue during design.
- [ ] **Verify compatibility and edge cases.** Allocate event state from audited flags or variables without changing save layouts. Preserve retail Jirachi record encoding and review met-location and fateful-encounter handling for Gen III trading and Pal Park. Document legality-checker limitations for a custom wild encounter. Test capture, knockout, flee, loss, both exits, save/reload before and after resolution, and restoration of the original encounter tables. Check that the NPCs do not reappear and normal passage remains usable. [Jirachi lore](https://sg.portal-pokemon.com/pokedex/0385/) · [Mt. Moon](https://bulbapedia.bulbagarden.net/wiki/Mt._Moon)

## Milestone 5 — Quality-of-life pass and cartridge release

### Additional feature checklist

- [ ] **Old Sea Map and Faraway Island.** Plan an optional Mew quest inspired by Emerald. The S.S. Aqua takes the role of Emerald's S.S. Tidal on a special round trip to Faraway Island. Reserve the S.S. Anne for its original event and the Johto journey, and the Seagallop Ferries for the Sevii Islands and their ticketed destinations. Write original dialogue that follows the mood of Emerald's scene, with a faded chart, a skeptical port attendant, and an experienced sailor willing to investigate. Design an original island layout, clues, and encounter sequence. Verify the intended fateful encounter flag and test trading and Pal Park compatibility.
  - [ ] **Unlock from the Johto port.** Finish the League and Celio's quest, then complete the maritime clue quest in Johto. Require at least **150 unique species caught** in the National Pokédex as a proposed threshold. The quest giver awards the Old Sea Map when all requirements are met. The S.S. Aqua's captain at the Johto port offers the Faraway Island expedition and return trip.
  - [ ] Verify that 150 species can be registered through ordinary single-cartridge play before the Mew quest. Count caught species, including evolved and traded species registered as caught, once each. Display the current count and requirement to the player. Recheck eligibility when returning to the quest giver and handle a full Bag with a later claim.
  - [ ] Track map receipt and Mew capture in audited save flags. Provide a retry after fleeing or defeating Mew and verify return travel, save/reload and a single capture.
  - [ ] Audit whether the Old Sea Map item already exists in the base and reserve a compatible item ID if needed. Test a full Bag and avoid changing retail item IDs. [Emerald event](https://bulbapedia.bulbagarden.net/wiki/Old_Sea_Map) · [Faraway Island](https://bulbapedia.bulbagarden.net/wiki/Faraway_Island)

- [x] **Visible day and night cycle (implemented 2026-12-28).** EarthBrown tints outdoor maps by the [in-game clock](earthbrown-clock.md)'s period. Time-based wild encounters and NPC schedules remain separate uses of the clock.

  | Period | Hours | Look | Red, green, blue (of 64) |
  | --- | --- | --- | --- |
  | Morning | 05:00–08:59 | Faint warm sunrise | 64, 59, 55 |
  | Day, and clock not set | 09:00–16:59 | Original colors | 64, 64, 64 |
  | Evening | 17:00–19:59 | Amber sunset | 64, 49, 35 |
  | Night | 20:00–04:59 | Dim blue, lit windows | 34, 38, 53 |

  - **Where.** Towns, cities, routes, ocean routes and underwater maps, including sprites. Viridian Forest and Berry Forest count as routes and keep their shade underneath. Interiors, caves, battles, menus, dialogue boxes and the Continue recap keep their original colors.
  - **Changes.** A period that changes while the player is outdoors blends in over about a second and waits for a screen or weather fade to finish. Returning from a warp, menu, battle or Continue shows the current period at once.
  - **Palettes.** The tint is applied to the colors on their way to palette RAM. The game's palette buffers are not changed by it, so it cannot build up, and weather and fades work as before. VBlank can arrive while a frame's colors are still being composed, so there are two tinted copies: VBlank reads the last complete one while the other is composed, and one pointer store swaps them. Until the first is complete it sends the game's faded buffer. The two copies and their working data take 3,288 bytes of the 114,688-byte heap, only while a tint shows outdoors; static EWRAM grows by 8 bytes. A failed `Alloc` stops the game on the retail assert, so the lighting first asks whether the block fits and stays in daylight colors when it does not.
  - **Windows.** At night, house, Pokémon Center and Mart glass and the windows of Oak's lab turn warm. The house glass shares a palette with ponds and Mart roofs, so EarthBrown copies that palette into background palette 7, which no outdoor tileset uses, and draws only the listed window tiles with it. Windows drawn in other palettes stay dark, and a door is unlit while its opening animation plays. New outdoor tilesets must leave palette 7 free and add their window tiles to the list.
  - **Code.** [Lighting](../src/earthbrown_lighting.c), with small EarthBrown-only hooks in the palette transfer, map drawing and main loop. No save data is added.
  - **Test results (2026-12-28).** `python tests/lighting/run.py` passed all 13 jobs (396 checks) in mGBA 0.11.0: both sides of each boundary and midnight, a change while standing still, fades, rain, map connections, indoors and back, a sign, the Options menu, the Help screen, a wild battle, windows, Viridian Forest, save and Continue, the frame-counter fallback, mGBA's virtual RTC, a full heap and the VBlank race below. It reads palette RAM against the game's own buffers and uses warps, memory writes to the saved time and direct calls to set up cases. The [clock](../tests/clock/run.py) suite passed 29 jobs (505 checks), including the no-RTC fallback, rollback and link setup; its two `--prechange` upgrade jobs were not part of this run. The [PC window](../tests/pcwindow/run.py) and [party swap](../tests/partyswap/run.py) suites passed on the build before the VBlank fix and were not rerun. `make compare_firered` and `make compare_firered_rev1` matched. The linked EarthBrown content is 15,403,920 bytes and the image is 16 MiB.
  - **VBlank race (fixed 2026-12-28).** The first version published its buffer before filling it and then recomposed it in place, so a VBlank during composition could show black or a mix of old and new tints. The [race job](../tests/lighting/race_test.lua) runs a disposable copy of the ROM in which a chosen palette copy inside composition [waits for a real VBlank](../tests/lighting/stall.s), then reads palette RAM just after that VBlank's transfer. To repeat it on another build, pass `--earthbrown` and `--jobs race`.

    | VBlank arrives during | Palette RAM before the fix (of 512 colors) | After |
    | --- | --- | --- |
    | First composition as night falls, two points | 415 and 293 black | all 512 from the faded buffer |
    | First composition on arriving at night, three points | 415, 293 and 109 black, the rest partly tinted | all 512 from the faded buffer |
    | Retint of every palette, four points | before anything is written, correct; later, 121, 197 and 258 already new | all 512 from the previous tint |
    | Retint of a few palettes, three cases | 15, 30 and 15 already new | all 512 from the previous tint |
    | The immediate copy as a fade begins | 60 black | all 512 from the previous tint |

    Every case showed the complete new palette once composition finished, in both builds. With a full heap the earlier build stopped on the allocation assert.
  - **Not tested.** Real hardware, including a cartridge RTC and how the colors look on a GBA or DS screen; emulators other than mGBA; link play; Pal Park; the Continue recap; and thunderstorm, fog, ash and sandstorm weather. The race job forces the VBlank; how often composition overruns one in ordinary play was not measured. A VBlank during a heap reset or release, or partway through the fade's CPU copy, was not forced, and `MODERN=1` builds were not built.

- [ ] **Trade evolution service.** Add a reachable NPC who returns the player's selected Pokémon after triggering its eligible trade evolution. Preserve identity, moves, IVs, EVs, friendship and held-item requirements and consumption. Handle Everstone, cancellation, Eggs and invalid selections. Cover ordinary trade evolutions and held-item evolutions, and verify real GBA trades still work. A trade-back NPC is the intended convenience feature. A community-described code-execution workaround is outside the normal gameplay design. [Trade evolutions](https://bulbapedia.bulbagarden.net/wiki/Trade_Evolution)
- [x] **Altering Cave (implemented).** EarthBrown puts Zubat and the eight alternate species in one always-available pool in the cave's existing location, behind the existing Rainbow Pass and Surf requirements. One pool was chosen over a rotating or NPC-unlocked table so that no new save state, clock or Johto content is needed and nothing can be missed. Walking encounter rate stays at FireRed's 5. Each land slot keeps the level its species' retail table has in that slot.

  | Species | Slots | Levels | Weight |
  | --- | --- | --- | --- |
  | Mareep | 0 | 7 | 20% |
  | Pineco | 1 | 25 | 20% |
  | Houndour | 2 | 14 | 10% |
  | Teddiursa | 3 | 26 | 10% |
  | Aipom | 4 | 22 | 10% |
  | Shuckle | 5 | 24 | 10% |
  | Smeargle | 8, 9 | 20, 26 | 8% |
  | Stantler | 6, 10 | 28, 20 | 6% |
  | Zubat | 7, 11 | 6, 14 | 6% |

  The pool is the `earthbrown_land_mons` entry in [wild_encounters.json](../src/data/wild_encounters.json). `VAR_ALTERING_CAVE_WILD_SET` is preserved and ignored by EarthBrown's [encounter](../src/wild_encounter.c) and [Pokédex area](../src/wild_pokemon_area.c) lookups. On 2026-12-27 `tests/alteringcave` passed in mGBA 0.11.0; hardware checks remain. If the Johto chapter later moves or gates the cave, keep every species reachable offline. [Altering Cave](https://bulbapedia.bulbagarden.net/wiki/Changing_Cave)
- [ ] **In-game clock.** Evaluate Emerald's RTC and local-time offset implementation for the GBA target. Design clock setup and adjustment, day/night boundaries, save persistence, and a playable fallback for boards without working RTC hardware. Budget any state within the existing save blocks. Use the clock for Espeon and Umbreon friendship evolutions and audit other time-based evolutions. Test midnight rollover, power cycles, missing RTC and link/Pal Park save compatibility. [Emerald RTC source](https://github.com/pret/pokeemerald/blob/master/src/rtc.c)
  - **Clock foundation (implemented 2026-12-28).** Optional setup, viewing and adjustment at the bedroom wall clock, RTC time with a software fallback, save persistence and shared time queries. Other time-based content and physical hardware tests remain. [Clock document](earthbrown-clock.md)
  - **Espeon and Umbreon (implemented 2026-12-28).** The only time-based entries in the evolution table. `tests/eeveeevo` passed 19 jobs (586 checks) in mGBA 0.11.0; hardware, trading, link battles and Pal Park are untested with an evolved Eevee. See [Eevee's evolutions](earthbrown-clock.md#eevees-evolutions).
- [ ] **Deoxys form NPC.** Plan a repeatable NPC or meteorite interaction offering Attack, Defense and Speed forms. Review `GetDeoxysStat` and `SetDeoxysStats` before choosing how to persist the selection. Generation III normally derives Deoxys's form from the game version. Define behavior for multiple Deoxys, PC deposits, reloads, stat recalculation, retail trades and Pal Park. Preserve retail record encoding and test link battles against stock games. Consider Normal Form as an additional choice. [Generation III forms](https://bulbapedia.bulbagarden.net/wiki/Deoxys%2A_%28Pok%C3%A9mon%29)

**Event islands (implemented).** EarthBrown awards the Mystic and Aurora Tickets after the Hall of Fame and grants missing ones when an eligible save is continued. The Switch target awards them only when a Champion Ribbon is newly given and skips both if the Aurora Ticket is held; EarthBrown checks `FLAG_SYS_GAME_CLEAR` and each ticket separately. A ticket that does not fit in the Bag is retried at the next Continue or League clear, so there is no retry NPC. `EARTHBROWN_MYSTIC_TICKET` controls the Mystic Ticket and the Navel Rock ferry. `python tests/eventtickets/run.py` covers both settings in mGBA; hardware checks and capture-state checks across repeated island visits remain. [Hall of Fame ticket code](../src/post_battle_event_funcs.c#L51) · [Vermilion ferry scripts](../data/maps/VermilionCity/scripts.inc#L56) · [Switch ticket behavior](https://www.serebii.net/fireredleafgreen/nintendoswitch.shtml)

Prioritize navigation and collection features that support the expanded game. A short list is better encounter-area hints, readable quest status, faster repeat dialogue, and a reliable return to Kanto or the Sevii Islands. Treat options such as reusable TMs and faster traversal as separate design decisions because they change progression and rewards.

Release when these checks pass on the intended hardware and in an emulator:

- A fresh save can clear Kanto, finish the Sevii objective, travel to Johto, finish the expansion, and return.
- All three Kanto and Johto starter choices, both fossils, both Dojo rewards, and all three beasts have documented routes on one save. Every species on the release availability list has a reachable acquisition method.
- Save, power off, and reload with the player in each region. Check party, boxes, items, badges, quest state, and roamer state. Verify the previous save survives an interrupted save on a disposable test file.
- Verify the ROM stays within the board's capacity and the GBA's 32 MiB window. Repeat representative map transitions, menu operations, and battles on hardware.
- Pass the [retail link and Pal Park test matrix](earthbrown-compatibility.md#hardware-test-matrix), including a trade and a migration of Pokémon caught in Johto. Confirm the save preserves Johto quest and roamer progress after the DS rewrites it.
- Produce a versioned `earthbrown.gba`, build instructions, a checksum, and a short release note describing the supported save version and hardware tested.

The first playable deliverable is **repaired Kanto with the combined wild encounters, plus one returnable Johto chapter**. That build proves the save, travel, capture, and hardware foundations before the rest of the region depends on them.
