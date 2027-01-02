# EarthBrown bug-fix checklist

Track fixes individually against English GBA FireRed 1.1. The EarthBrown target uses `EARTHBROWN` to select its changes. Preserve the matching stock builds and consult the [compatibility guide](earthbrown-compatibility.md) before changing save data or battle behavior.

## Reviewed fixes

- [x] **Roaming Roar** — Prevent Roar from deactivating a fleeing roamer. The mGBA harness covers Roar, player escape, roamer escape, capture and defeat across save and reload.
- [x] **Roaming IV truncation** — Restore all six saved IVs when constructing the encounter. The mGBA harness checks the encounter, re-encounter and caught Pokémon against a known spread and stock FireRed.

- [x] **Roamer status width** — `CreateRoamerMonInstance` now widens the saved `u8` status to `u32` under `EARTHBROWN`, so Cool, Beauty and Cute no longer leak into the encounter's status. Review confirmed all 12 saved mGBA results against the current ROM images.

  Evidence (2026-12-26, mGBA 0.11.0, `tests/roamer/run.py`): `make earthbrown` and `make compare_firered_rev1` (`OK`) both passed, and all 12 cases passed (the ten Roar/IV cases plus `status` on each build). The `status` case seeds status `0x40` and Cool/Beauty/Cute 17/34/51, reads the new encounter before battle, escapes, saves, then repeats in a new mGBA process.

  | Build | Status word before battle | After reload | Cool/Beauty/Cute, both times |
  | --- | --- | --- | --- |
  | FireRed 1.1 (control) | `0x33221140` | `0x33221140` | 17/34/51 |
  | EarthBrown | `0x00000040` | `0x00000040` | 17/34/51 |

  The saved record keeps only the low status byte, so a badly poisoned roamer's toxic counter is not carried between encounters. Hardware, link and Pal Park tests have not been run.

- [x] **Mail corruption** — Keep held Mail and its records consistent during battle, storage, and trades. Codex reviewed the receive validation and reran the mGBA trade regression. Hardware verification is tracked below.

  Cause: Knock Off empties a battler's item only for the battle, so the party Pokémon still holds its Mail. Recycle then writes the item last used up in that battle position over the Mail in the party. The Mail record stays occupied with no owner. Retail blocks Thief and Trick after Knock Off but not Recycle. Enough stranded records leave no free party record, and stock then writes new Mail to record 255, past the end of `SaveBlock1`.

  Change (`EARTHBROWN` only):

  - `Cmd_tryrecycleitem` (`src/battle_script_commands.c`): outside link battles, Recycle fails for a player Pokémon whose party data holds Mail.
  - `src/mail_data.c`: Mail counts as owned only if its index is 0–5 and that record names the held Mail item. Send to PC refuses anything else.
  - `src/party_menu.c`: an unowned Mail item gets the plain Give/Take menu. Giving Mail with no free party record is refused (party, Bag and Mailbox), and the Mailbox entry is kept.
  - `src/trade_scene.c`: the sent and received Mail indices are range checked, and another party Pokémon's record is never freed. Incoming Mail is attached only if its record names the item the received Pokémon holds; otherwise, or with no free party record, the Pokémon keeps its item and claims no record. Packet contents are unchanged.
  - Repair on load (`RepairStrandedPartyMail`, called from `LoadGameSave` in `src/save.c`): after a good save slot is read, party records 0–5 that no saved party Pokémon owns are erased, and an index that names no record of its own is reset. PC Mail is not touched. It checks the saved party, so the temporary parties used by special battles and the Quest Log recap cannot make real Mail look stranded. The erased messages are not moved to the PC Mailbox. The repair reaches Flash at the next save.

  Evidence (2026-12-26, mGBA 0.11.0): `rtk make earthbrown` passed and `rtk make compare_firered_rev1` reported `OK`. `python tests/mail/run.py` passed all 15 cases and `python tests/roamer/run.py` passed all 12. EarthBrown SHA-1 `1655e4f343e3be47d5470352aa7ce5b3fdbb5d71`; FireRed 1.1 `dd5945db9b930750cb39d00c84da8571feebf417`. Saves were disposable.

  | Case | FireRed 1.1 (control) | EarthBrown |
  | --- | --- | --- |
  | Knock Off, then Recycle, on a Mail holder (real battle menus, save, reload) | Holds Cheri Berry, Mail record stranded | "But it failed!", Mail and record unchanged |
  | Same turns, Nugget instead of Mail | Recycles the berry | Same |
  | Give, write, read, send to PC, Mailbox give, lose message, cancel, give/take Nugget, save, reload | Expected state at each step | Same |
  | Held Mail with index 40 | Offers Read/Take Mail (not run further) | Give/Take menu; Take returns the item, records unchanged |
  | Six stranded party records, give Mail from party | Opens the writing screen with index 255 | Refused; records, Bag and Pokémon unchanged (also from the Bag) |
  | Six stranded party records, give from Mailbox | PC Mail erased | PC Mail kept |
  | Save with stranded, unrelated, valid and PC records, loaded through the title screen | Unchanged | Stranded records erased and bad indices reset; valid Mail, PC Mail, held items and PC storage kept; same after a second save and load |
  | Save that stock stranded by battle, loaded in EarthBrown, saved, loaded in stock again | Record stranded before the repair | Record freed; Cheri Berry and other Pokémon kept; stock reads the repaired save |

  The menu cases also check that the other party Pokémon and PC storage are unchanged. Direct calls to the game's functions cover indices 0, 5, 6, 15, 16, 254 and 255, a mismatched record, the repair with the party in RAM emptied, Recycle in wild, Trainer Tower and link-flagged states, Daycare deposit, and the trade swap with good and bad indices. The trade calls also check that matching Mail is copied whole to its party record, and that a mismatched record (berry or other Mail held) or a full party Mail list leaves the held item and all party and PC records unchanged. The mismatch cases failed before the item check was added.

  Codex reviewed the build with SHA-1 `1cb60f6a05b36d4ce190b125655cb16170c7878f`: it reran all eight EarthBrown cases and two healthy FireRed controls from the harness. A separate mGBA check verified that the game fell back to the older save slot and repaired its Mail while preserving PC storage. The compiled save sector layout matches stock FireRed 1.1.

  Review follow-up. In a local trade test, a mismatched incoming Mail record replaced the Pokémon's held item. Require the record's item ID to match the Pokémon's held item before attaching it. Add a regression that verifies the held item survives and the invalid Mail reference is cleared. Done on 2026-12-26: the item check is in `ReceivePartnerMail`, the regression is in the `logic` scenario, and the results above are from the new build.

  Codex verified the current build with SHA-1 `1655e4f343e3be47d5470352aa7ce5b3fdbb5d71`. All 15 recorded Mail cases passed log checks. Fresh mGBA runs of `logic` and `repair` passed. Valid Mail copied in full. Mismatched Mail and full party Mail storage preserved the held item and all existing Mail records, and cleared the incoming Mail reference. The compiled save sector layout matched FireRed 1.1.

- [x] **PC window leak** — Release the storage menu window on dismissal after clearing its tilemap, without queuing DMA from the freed window buffer. Codex reviewed the follow-up and reran the full mGBA suite.

  Cause: the Pokémon Storage menu (Withdraw, Deposit, Move, Move Items, See Ya!) adds its window in `CreatePCMainMenu`. The B / See Ya! branch of `Task_PCMainMenu` (`src/pokemon_storage_system_menu.c`) clears the window but never removes it, so each visit keeps one window slot and a 5,440-byte tile buffer. Entering a storage screen frees every overworld window, which releases them. The top PC menu and the player's PC already remove their windows.

  First change (`EARTHBROWN` only): that branch called `RemoveWindow` after clearing the window; the review follow-up below revises it. No save, link or Pokémon data is touched.

  Evidence (2026-12-26, mGBA 0.11.0): `rtk make earthbrown` passed and `rtk make compare_firered_rev1` reported `OK`. `python tests/pcwindow/run.py` passed. EarthBrown SHA-1 `f92b3e65424f751dd0f7299a119fc25e6eb38501`; FireRed 1.1 `dd5945db9b930750cb39d00c84da8571feebf417`. Each ROM started a new game with no save file. Every menu was driven by button presses from the PC in Viridian's Pokémon Center; setup (party, warp) called game functions.

  | Check | FireRed 1.1 (control) | EarthBrown |
  | --- | --- | --- |
  | Open, dismiss storage menu with B, log off | 5 cycles, one more window each | 40 cycles |
  | Same with See Ya!, then Log Off | 5 cycles, one more window each | 40 cycles |
  | `RemoveWindow` calls on the menu's slot per dismissal (breakpoint) | 0 | 1 |
  | Extra overworld windows / heap bytes after the cycles | 10 / 54,400 | 0 / 0 |
  | Withdraw, Deposit, Move and Move Items screens, back, then dismiss | not run | menu window restored, released once |
  | Player's PC and back (then B, then Log Off) | not run | windows unchanged |
  | PC reopens and takes input afterwards | not run | B and See Ya! both work |

  Independent rerun on the same ROM hashes confirmed the stock leak and all 80 EarthBrown dismissal cycles. The 300-second limit ended that run during the final Player's PC checks. A shorter instrumented run completed all submenu and reopen checks.

  Review follow-up. `ClearStdWindowAndFrame(windowId, TRUE)` queues a copy from the window's tile buffer, which `RemoveWindow` frees. A separate mGBA probe confirmed a pending 5,440-byte transfer from that buffer on both B and See Ya! exits. Clear the tilemap and transfer only the tilemap before freeing the window, following the Player's PC cleanup pattern. Verify the graphics transfer no longer references the dismissed window buffer and rerun the window and heap checks.

  Follow-up change (2026-12-26, `EARTHBROWN` only): the branch now calls `ClearStdWindowAndFrame(tWindowId, FALSE)`, `RemoveWindow`, then `ScheduleBgCopyTilemapToVram(0)`, so no graphics copy is queued from the storage window. The window is still removed once, and stock code is unchanged.

  Test addition: at the `RemoveWindow` breakpoint for the window ID held by the menu task, `tests/pcwindow` reads all 128 DMA3 requests and fails if a pending one reads from the 5,440-byte tile buffer. It also requires at least one pending request, to show the queue is being read.

  Evidence (mGBA 0.11.0): `rtk make earthbrown` passed, `rtk make compare_firered_rev1` reported `OK`, and `rtk python tests/pcwindow/run.py` passed with the default 600-second limit per ROM, final submenu and reopen checks included. EarthBrown SHA-1 `ff657371019fbb6290ac36a15408a427f951546d`; FireRed 1.1 `dd5945db9b930750cb39d00c84da8571feebf417`. Run against the previous EarthBrown build (`f92b3e65…`), the new check failed on the first B dismissal with 5,440 bytes still to be read from the buffer.

  | EarthBrown dismissals inspected | B | See Ya! | DMA bytes reading the buffer |
  | --- | --- | --- | --- |
  | Open and dismiss cycles | 40 | 40 | 0 |
  | After Withdraw and Move (B), Deposit and Move Items (See Ya!) | 2 | 2 | 0 |
  | Reopen after all checks | 1 | 1 | 0 |

  All 86 dismissals released the window exactly once, with overworld windows and heap back at their starting values. Player's PC round trips (B, then Log Off) left windows and heap unchanged. The FireRed control still kept one more window per visit over 5 B and 5 See Ya! cycles.

  Independent review confirmed both recorded ROM hashes and the previous build's expected regression failure. A fresh full run passed on EarthBrown and the FireRed control. All 86 EarthBrown releases had zero pending DMA bytes from the dismissed window buffer. The stock control retained 10 windows and 54,400 heap bytes after its 10 dismissals.

  Remaining verification

  - [x] Dismiss after the "party full" and "only one Pokémon" messages. A separate mGBA run verified both B and See Ya! after each message, with no pending DMA reads from the window buffer and no change in window or heap usage.
  - [ ] Check the allocation-failure return when entering a storage screen.
  - [ ] Smoke-test the Hall of Fame and Prof. Oak's PC entries.
  - [ ] Test repeated dismissal on physical hardware.

- [x] **Party reorder buffer leak** — Free both animation buffers after each completed party swap.

  Cause: `SwitchSelectedMons` (`src/party_menu.c`) allocates `sSlot1TilemapBuffer` and `sSlot2TilemapBuffer` for the slide animation. `Task_SlideSelectedSlotsOnscreen` ends the animation with both `Free` calls commented out, and the next swap overwrites the pointers. Each swap strands 248 bytes (slot 1 with another) or 216 bytes (two of slots 2–6) in two blocks. Returning to the field resets the whole heap (`MoveSaveBlocks_ResetHeap`), so the leak builds up only while the party menu session lasts and cannot be seen after closing it.

  Change (`EARTHBROWN` only): free both buffers once the slide has finished, before `FinishTwoMonAction`. The buffers are read only by CPU copies (`CopyRectToBgTilemapBufferRect` into BG0's tilemap buffer). The VRAM copy queued in that frame reads BG0's buffer, not these. Cancelling a swap returns before anything is allocated. No save, link or Pokémon data code changes.

  Evidence (2026-12-26, mGBA 0.11.0): `rtk make earthbrown` passed, `rtk make compare_firered_rev1` reported `OK`, and `rtk python tests/partyswap/run.py` passed. EarthBrown SHA-1 `6e037d846c845fc5812b5177ca6f00057b8dc24a`; FireRed 1.1 `dd5945db9b930750cb39d00c84da8571feebf417`; previous EarthBrown `ff657371019fbb6290ac36a15408a427f951546d`. Each ROM started a new game with no save file and three different Pokémon. The start and party menus were driven by button presses; setup called game functions. Thirty swaps ran across all slot pairs with the menu open, then one more after reopening.

  | Check | FireRed 1.1 (control) | Previous EarthBrown | Fixed EarthBrown |
  | --- | --- | --- | --- |
  | Party menu heap, before → after 30 swaps | 27,032 → 34,152 | 27,032 → 34,152 | 27,032 → 27,032 |
  | Live blocks, before → after | 15 → 75 | 15 → 75 | 15 → 15 |
  | Slide buffers released over 31 swaps | 0 | 0 | 62 |
  | Field heap before, after close, after second close | 11,520 each | 11,520 each | 11,520 each |
  | Harness verdict | Pass (leak expected) | Fail (every swap) | Pass |

  The full 100-byte record in each slot matched the expected order after every swap. Six cancels (B, A on the same Pokémon, A on CANCEL, each three swaps in and after all 30) changed neither order nor heap. The order survived closing and reopening the menu. A breakpoint on `RequestDma3Copy` saw 1,767 requests during the slides, none reading either buffer, and no pending request read a buffer when it was freed.

  Independent review reproduced the 7,120-byte leak on the archived pre-fix EarthBrown ROM and in stock FireRed 1.1. The same harness passed on the rebuilt EarthBrown ROM with no heap or block growth, 62 releases, and no DMA source overlap. The FireRed 1.1 comparison reported `OK`. A separate six-swap run with an Egg in the party also passed, including swaps that moved the Egg and one more swap after reopening.

  Still to verify: saving and reloading the new order, physical hardware, link play, and Pal Park. The Mail, roamer, and PC window suites were outside this focused run.

- [x] **Evolution move-learning blackout** — Keep the move-learning prompt visible after evolution when A and B are newly pressed on the same frame.

  Trigger: a Pokémon with four moves evolves and tries to learn another. At "Delete a move to make room for …?", with YES highlighted, newly press A and B on the same frame. B one frame before A, or one frame after it, behaves normally.

  Cause: `MVSTATE_HANDLE_YES_NO` in `Task_EvolutionScene` (`src/evolution_scene.c`) tests A and B with two separate `if`s. A selects the move selection screen and starts a fade to black. B, in the same frame, replaces the next state with "Stop learning?", which never fades back in. That prompt runs and takes input behind the black screen. The blind inputs still work: YES returns to the Bag, and NO then YES reaches the move selection screen, which redraws. FireRed 1.1 does the same. The battle prompt already uses `else if`, and trade evolution reads one menu result, so neither was changed (source inspection only).

  Change (`EARTHBROWN` only): A is ignored when B is newly pressed in the same frame. B already decided which prompt came next, so only A's fade is removed. A alone, B alone and the "Stop learning?" prompt behave as before. No save, link or Pokémon data code changes.

  Evidence (2026-12-26, mGBA 0.11.0, `tests/evolearn/run.py`): `rtk make earthbrown` passed and `rtk make compare_firered_rev1` reported `OK`. EarthBrown SHA-1 `41aa5546896ebcf783780ad2543bc30746b53a51`; FireRed 1.1 `dd5945db9b930750cb39d00c84da8571feebf417`; pre-fix EarthBrown `6e037d846c845fc5812b5177ca6f00057b8dc24a`. Each case started a new game with no save file. A level 9 Metapod with four moves was raised with a Rare Candy from the Bag; setup called game functions, then buttons only.

  ```powershell
  rtk proxy python tests/evolearn/run.py --roms pokefirered_rev1 build/evolearn-test/prefix/pokeearthbrown pokeearthbrown
  ```

  | Case | FireRed 1.1 (control) | Pre-fix EarthBrown | Fixed EarthBrown |
  | --- | --- | --- | --- |
  | A+B, NO, then replace Tackle (`ab-replace`) | Black, as expected | Fail: 0% of screen lit | Pass |
  | A+B, then give up the move (`ab-decline`) | Black, as expected | Fail: 0% of screen lit | Pass |
  | A+B on "Stop learning?" still means NO (`ab-on-stop`) | Pass | Pass | Pass |
  | B one frame before A; A one frame before B | Pass | Pass | Pass |
  | Normal A replacement; normal B decline | Pass | Pass | Pass |
  | Hold B to cancel evolution | Pass | Pass | Pass |

  The prompt takes input 123 frames after A+B (limit 300). Every screenshot is decoded: each prompt needs a lit message box and Yes/No box, and DOWN/UP must move the cursor in memory and on screen. In the black cases the screen was still black more than 600 frames later while the cursor moved in memory. Every case checks species and moves, then returns to the Bag and field and confirms input works there; unchanged moves also keep their PP. Screenshots are under `build/evolearn-test/`, which the next run overwrites.

  Independent review confirmed that B's branch still selects the same next prompt and A can no longer schedule the conflicting fade. The fixed ROM passed all eight mGBA cases, and the FireRed 1.1 comparison reported `OK`. A separate mGBA probe with L=A enabled reproduced the pre-fix blackout with L+B and confirmed that replacement and decline both work on the fixed ROM. L alone still opens move selection.

  The pre-fix `.gba` and `.elf` are in `build/evolearn-test/prefix/`. Saving after evolution, physical hardware, link play and Pal Park remain untested. The other suites were outside this focused run.

- [x] **Delayed Ability status cure** — Apply status-curing Abilities on entry, including lead and faint replacement. Check switching and Trace. **Reviewed 2026-12-27.** Follow-up reviewed.

  Cause: the status-curing check (`ABILITYEFFECT_IMMUNITY`) runs only as a move ends (`MOVEEND_IMMUNITY_ABILITIES`). Battle start (`TryDoEventsBeforeFirstTurn`), faint replacement (`BattleScript_HandleFaintedMon`, `HandleFaintedMonActions`) and Trace never run it, so a paralyzed Limber Pokémon keeps PAR, and moves at a quarter of its speed, until the first move ends. A voluntary switch already runs it (`BattleScript_ActionSwitch`), so it was delayed only for a Trace holder, whose Ability is copied after that check.

  Change (`EARTHBROWN` only, skipped when `BATTLE_TYPE_LINK` is set):

  - `Cmd_switchineffects` (`src/battle_script_commands.c`): cure after Spikes damage and switch-in Abilities, before switch-in items. This covers faint replacement and ordinary switching.
  - `TryDoEventsBeforeFirstTurn` (`src/battle_main.c`): cure leads after switch-in Abilities, Intimidate and Trace, before switch-in items and the first action menu.
  - `HandleFaintedMonActions` (`src/battle_util.c`): when a Trace holder has just entered, cure right after Trace copies, before held Berries.

  The existing "cured its … problem!" message and status icon update are reused. As at the end of a move, the check covers every battler. No save, link packet or Pokémon record data changes.

  Differences from FireRed 1.1 outside link battles:

  - The entering Pokémon is cured before the next move or action menu, so turn order uses its real Speed.
  - A replacement that would have eaten a Berry to cure the same status keeps the Berry.
  - A cured Pokémon takes no end-of-turn poison or burn damage for the removed status (source inspection only).
  - No game-logic `Random()` calls are added. The battle RNG also advances every frame, so the extra message shifts later rolls, as any on-screen delay does.

  Evidence (2026-12-27, mGBA 0.11.0, `tests/abilitycure/run.py`): `rtk make earthbrown` passed and `rtk make compare_firered_rev1` reported `OK`. EarthBrown SHA-1 `ad96908418a076d2a3fd49a40beb0b423cfb642c`; FireRed 1.1 `dd5945db9b930750cb39d00c84da8571feebf417`; pre-fix EarthBrown `41aa5546896ebcf783780ad2543bc30746b53a51`. Each case started a new game with no save file and fought a scripted wild battle from the ordinary menus. The pre-fix `.gba` and `.elf` are in `build/abilitycure-test/prefix/`. Stock and fixed EarthBrown passed all 16 cases; the pre-fix build passed 9 and failed the 7 that show the delay, so the command exits with code 1.

  ```powershell
  rtk proxy python tests/abilitycure/run.py --roms pokefirered_rev1 build/abilitycure-test/prefix/pokeearthbrown pokeearthbrown
  ```

  Status is read the first time a move starts, or the player is asked to act, after the Pokémon enters. PAR is paralysis, BRN is burn.

  | Case (incoming Ability) | FireRed 1.1 (control) | Pre-fix EarthBrown | Fixed EarthBrown |
  | --- | --- | --- | --- |
  | `lead` (Limber) | PAR; foe moves first | Fail: PAR | Cured; player moves first |
  | `faint` replacement (Limber) | PAR | Fail: PAR | Cured |
  | `switch`, ordinary (Limber) | Cured | Pass | Cured |
  | `trace-lead` (Trace copies Limber) | PAR | Fail: PAR | Cured |
  | `trace-faint` | PAR | Fail: PAR | Cured |
  | `trace-switch` | PAR | Fail: PAR | Cured |
  | `foe-lead` (wild Limber) | PAR | Fail: PAR | Cured |
  | `faint-berry` (Limber, Cheri Berry) | Cured, Berry eaten | Fail: Berry eaten | Cured, Berry kept |
  | `control-faint` (Limber, burned) | BRN | Pass | BRN |
  | `control-trace` (Trace copies Run Away, paralyzed) | PAR | Pass | PAR |
  | `link-lead`, `link-faint` | PAR | Pass | PAR |
  | `link-trace-lead`, `link-trace-faint`, `link-trace-switch` | PAR | Pass | PAR |
  | `link-switch` | Cured | Pass | Cured |

  Every case checks that the battle reaches its later action menus, that the healthbox PAR icon agrees with memory at each one, and that the player can run. The `Random()` calls made by game logic before the check match the control in every case. Controls and link cases also match the control's turn order, `Random()` calls and RNG advances outside VBlank (see the 2026-12-30 note below).

  Codex review follow-up (2026-12-27). `TryCureStatusOnEntry` wrote `gBattlescriptCurrInstr = BattleScript_FaintedMonEnd` before the link check, so a link-flagged call changed the battle-script cursor although the cure was skipped. It now returns on `BATTLE_TYPE_LINK` before that write. `TryCureStatusInScript` never wrote the cursor when flagged, and `TryCureStatusAfterTrace` only reaches it through the guarded helper.

  In each `link-*` case the harness records the cursor at every flagged helper call, puts a marker value there for the length of the call, and restores it on return, so a write is caught even when the value would not change. Each case must reach its expected call sites with the flag set. The pre-guard build (SHA-1 `9bf69d117a610cb825a5b6c5e60ab53f07f26880`, kept in `build/abilitycure-test/preguard/`) failed all six link cases on the cursor, while its status, turn order and RNG matched stock. Stock and the pre-fix build have no helpers to check.

  | Flagged call site | Cases | Pre-guard cursor | Fixed |
  | --- | --- | --- | --- |
  | Battle start (`TryDoEventsBeforeFirstTurn`) | all six | Changed: `0x00000000` to `BattleScript_FaintedMonEnd` | Unchanged |
  | After Trace, on switch | `link-trace-switch` | Changed to `BattleScript_FaintedMonEnd` | Unchanged |
  | After Trace, on faint replacement | `link-trace-faint` | Written; already held `BattleScript_FaintedMonEnd` | Unchanged |
  | `Cmd_switchineffects` | faint and switch cases | Unchanged | Unchanged |

  ```powershell
  rtk proxy python tests/abilitycure/run.py --roms pokefirered_rev1 build/abilitycure-test/preguard/pokeearthbrown --scenarios link-lead link-faint link-switch link-trace-lead link-trace-faint link-trace-switch
  ```

  Remaining gaps. The `link-*` cases only set `BATTLE_TYPE_LINK` in a local mGBA battle while Pokémon enter; no two-console battle was run. The cursor check covers the helper calls, not the cursor over a whole link battle against stock.

  - [ ] Cable and Wireless Adapter single battles with each supported retail partner, as host and guest: paralyzed Limber lead, faint replacement, switch and Trace. Both consoles must agree on timing and outcome.
  - [ ] Link double and multi battles, including the multi-battle faint replacement path.
  - [ ] Union Room battle, and EarthBrown to EarthBrown.
  - [ ] Physical hardware.

  Also not covered by the regression: trainer battles (the switch prompt and opposing replacements), doubles, Baton Pass, Roar and Whirlwind, Spikes, and curing Abilities other than Limber.

  Independent Codex review: verified the guard precedes the cursor assignment in `TryCureStatusOnEntry`. Rebuilt EarthBrown and checked `compare_firered_rev1` (`OK`), with ROM SHA-1 values matching those above. A fresh mGBA run passed all six link-flagged cases on stock FireRed 1.1 and fixed EarthBrown, including lead, replacement, switch and Trace paths. The archived pre-guard ROM failed the cursor assertion on the link lead (`0x00000000` changed to `0x081D8CC3`). Focused lead, faint and ordinary-switch runs passed on fixed EarthBrown; the archived pre-fix ROM reproduced the delayed cure for lead and faint. The broader 16-case results above are Claude's final run. Physical link play and the other battle paths listed here remain open.

  RNG mismatch follow-up (2026-12-30). At `0f5772939`, `control-faint` and `link-trace-switch` failed the old raw-`gRngValue` comparison: EarthBrown's value at the last action menu was two advances ahead of stock's. Game logic made the same `Random()` calls from the same places. The difference was one dropped frame. The end of the turn is a single main loop iteration several frames long, which stock finishes with about one scanline to spare. `EarthBrownClock_Update` or `EarthBrownLighting_Update` alone is enough to miss that VBlank: removing either call still failed, removing both passed, and stock code with only a short busy-wait produced EarthBrown's exact values. In `link-trace-switch` the link flag had already been cleared. No game code changed.

  The frame is real, so the action menu opens one frame later and later rolls in that battle draw from a shifted RNG state, as they would after a one-frame difference in input timing. The regression now subtracts the VBlank advances from each sample and compares the remainder with stock, and it compares the VBlank sites that call `Random()`. It no longer flags a difference in frame count alone. Link battles with the extra frame have not been tested on two consoles.

  Stricter VBlank check (2026-12-30). Subtracting every call from a known VBlank site let an extra call at that site pass, as Codex showed. The script now logs each entry to `VBlankIntr` and `VBlankCB_Battle`, taken from the ELF of the ROM under test, and every `Random()` call they make. Each run of either handler must make exactly one call, and a sample may only subtract calls that were logged. The battle handler does not run on every VBlank, so the expected count comes from the entries actually seen. A run already under way when counting starts, or still under way when the log ends, may lack its call but may not have two. In the three ELFs below, each handler has exactly one `bl Random`.

  Offline controls (`python -B tests/abilitycure/offline_controls.py`): the first 25 controls gave the required verdict for `control-faint` and `link-trace-switch`. A whole extra VBlank, with or without the battle callback, passes. An extra or missing call inside a handler run fails on the VBlank call count alone, even with the VBlank count and RNG adjusted to match. A call from a new place, a raised count with no logged call, a stray advance, a reseed, an extra battle `Random()` call and a broken link guard also fail. These controls use small built-in logs; `--run` applies them to a recorded run. On the archived 2026-12-30 logs, which have no handler entries, the stray-advance and reseed comparisons still fail as intended, the current build leaves the cursor alone in all six link cases, and the pre-guard build writes it in all six. The `link-*` cases cover the local guard branch only.

  Callback and completion checks (2026-12-30). Codex showed that two `VBlankCB_Battle` runs inside one `VBlankIntr` passed, because each made its one call. `VBlankIntr` calls the battle callback at most once, so the judge now rejects a second entry before the next `VBlankIntr` entry. The log records no interrupt exit: an interrupt is taken to last until the next one begins. A log that starts partway through an interrupt may hold one battle callback before the first recorded entry, including one seen only by its `Random()` call. A log that ends partway may lack calls. Separately, the offline judge accepted `done|0`, a repeated `done|1` and an `error` followed by `done|1`. It now shares one validator with the live runner, which wants exactly one `done|1` and no `error` record.

  Offline results for these changes: 47 of 47 controls gave the required verdict, the 25 earlier ones and 22 new ones (11 in each scenario). Turning off the callback check, its per-interrupt reset, the partial-callback rule or the new completion rule in a scratch copy made controls fail. A fake emulator drove the live runner through each completion case. On the archived logs, the RNG and link-guard checks above again gave 0 unexpected results, and 151 of 152 logs passed the completion validator. The other is an interrupted older-build run holding only `started|1`, with no verdict in `older.log`. Those logs have no handler entries, so they say nothing about the callback or per-run call counts.

  Earlier archives, in the `poke-earthbrown-abilitycure-rng` worktree and ignored by Git: `build/abilitycure-rng/runs/full/` with `full.log` (16 scenarios on each of the three ROMs, before the stricter check) and `build/abilitycure-rng/strict/` (offline control logs and mock harness).

  Final callback check (2026-12-30). Removing the last `VBlankCB_Battle` `Random()` record still passed, because the end of the log excused it. `VBlankIntr` makes its own call after the callback returns, so that call now closes the callback: a callback whose entry was logged must then have made exactly one call. A log that stops inside a callback, with no later `VBlankIntr` call, is still allowed. The new control removes only that record in each scenario; the judge without this check accepted both edits, on the built-in logs and on the fresh ones, and the fixed judge rejects both with the `VBlankCB_Battle` call-count diagnostic.

  Live run (2026-12-30, mGBA 0.11.0, private copy, new output directory). The worktree was fast-forwarded to `b4053ac11`, which holds the EWRAM audit, so the run used its `0x0203FD80` mailbox, shared stub and preflight guard. No game source differs from `0f5772939`. `compare_firered_rev1` reported `OK`, the EarthBrown build had nothing to do, and each ROM matched its ELF.

  | ROM | ROM SHA-1 | ELF SHA-1 | Result |
  |---|---|---|---|
  | FireRed 1.1 | `dd5945db9b930750cb39d00c84da8571feebf417` | `e734516ccdd356a8124595c42e0e0c77cce56c86` | 16/16 |
  | Pre-fix EarthBrown | `41aa5546896ebcf783780ad2543bc30746b53a51` | `0c2537a378e1679c057e983ec79449e2b24e20ef` | 9/16 |
  | EarthBrown | `68628652f720e06d7d72c2eaf83ee84122c849db` | `1f19fda0bd7085dcce5419a139ad1e8671234b06` | 16/16 |

  The seven pre-fix failures are the expected ones: `lead`, `faint`, `trace-lead`, `trace-faint`, `trace-switch`, `foe-lead` and `faint-berry`. `run.py` therefore exits with code 1. All 48 logs are complete, with no miscounted or repeated callback across 149,045 `VBlankIntr` and 124,912 `VBlankCB_Battle` entries, and replaying them offline gave the same totals.

  Commands, from the worktree (`--mgba` and `--workdir` were given as absolute paths):

  ```sh
  python -B tests/abilitycure/run.py --mgba <worktree>/build/abilitycure-rng/final/mgba/mGBA.exe --workdir <worktree>/build/abilitycure-rng/final/run --roms pokefirered_rev1 build/abilitycure-test/prefix/pokeearthbrown pokeearthbrown
  python -B tests/abilitycure/offline_controls.py
  python -B tests/abilitycure/offline_controls.py --run build/abilitycure-rng/final/run
  python -B build/abilitycure-rng/final/replay.py . build/abilitycure-rng/final/run
  python -B build/abilitycure-rng/strict/archived.py .
  python -B tests/test_scratch.py
  ```

  Offline controls gave 49 of 49 required verdicts on the built-in logs and again on the fresh logs: the 47 earlier ones and the two new ones. The archive replay gave 0 unexpected RNG or link-guard results, the completion validator again passed 151 of the 152 archived logs, and the 18 audit tests passed. The raw logs and outputs are kept in `build/abilitycure-rng/final/`, ignored by Git. SHA-1: `full.log` `ae1806169a97248bbb2f0ba7db070c59ad8669fc`, `offline-controls-fresh.log` `9db7547b1c0de06d15d22b0e95d25b1bef7790bd`, and `raw-logs.sha1`, which lists all 48 raw logs, `298fd35671ca14086c244eeb327531d1eab7782e`.

  Mixed retail cable and wireless battles and physical hardware are still pending. The `link-*` cases set the link flag locally and exercise only the link guard.

  Callback order check (2026-12-30). `VBlankIntr` calls the battle callback before its own `Random()` call, but the judge accepted a `VBlankCB_Battle` entry logged after that call. With the callback's record also removed from the last callback, the missing call passed, as if the log stopped inside the callback. The judge now rejects such an entry and names the interrupt. The check resets at each `VBlankIntr` entry. In a log that starts partway through an interrupt, it also applies once that interrupt's own call is seen.

  Two new controls in each scenario move the parent call ahead of the final callback entry, once keeping the callback's record and once removing it. The previous judge passed all four, on the built-in logs and on the archived ones (49 of 53 required verdicts on each). The updated judge gives 53 of 53 on each, and all four fail only on the callback order. Unedited and truncated logs still pass, and the missing-final-call control still fails on the call count.

  This was an offline change: no ROM was rebuilt, no stub assembled and mGBA was not run, so the live run above still stands for the emulator results. All 48 of its raw logs match `raw-logs.sha1`. Rejudged, every verdict line is identical to the saved `full.log`: FireRed 1.1 16/16, pre-fix EarthBrown 9/16 with the same seven failures, EarthBrown 16/16, and no order violation. The archived `replay.py` gave the same totals. `git diff --check` was clean.

  ```sh
  python -B tests/abilitycure/offline_controls.py
  python -B tests/abilitycure/offline_controls.py --run build/abilitycure-rng/final/run
  python -B build/abilitycure-rng/order/rejudge.py
  python -B build/abilitycure-rng/final/replay.py . build/abilitycure-rng/final/run
  sha1sum -c build/abilitycure-rng/final/raw-logs.sha1
  git diff --check
  ```

  The previous judge (`run-before.py`), `rejudge.py` and the outputs from before and after are in `build/abilitycure-rng/order/`, ignored by Git. Mixed retail cable and wireless battles and physical hardware are still pending. The `link-*` cases exercise only the link guard.

  Partial-interrupt order check (2026-12-30). A log can start inside a `VBlankIntr` with neither handler's entry recorded. The judge accepted a `VBlankCB_Battle` `Random()` record there after the parent's, although the callback runs first. It now rejects that order before the first recorded `VBlankIntr` entry, where the order state resets. Callback call then parent call, or the parent call alone, still passes.

  Three new controls in each scenario insert these records before the first interrupt entry and move the later sample counts and RNG states to match. The previous judge accepted the reversed pair (57 of 59 required verdicts on the built-in logs and on the archived ones). The updated judge gives 59 of 59 on each. The reversed pair fails on this diagnostic alone, in both `control-faint` and `link-trace-switch`:

  ```text
  VBlank callback order: the VBlankIntr under way when counting started recorded a VBlankCB_Battle Random() call after its own Random() call (1 in all)
  ```

  Offline again: no ROM was rebuilt, no stub assembled and mGBA was not run. All 48 raw logs match `raw-logs.sha1`, and every rejudged verdict line is identical to `full.log`: FireRed 1.1 16/16, pre-fix EarthBrown 9/16 with the same seven failures (`lead`, `faint`, `trace-lead`, `trace-faint`, `trace-switch`, `foe-lead`, `faint-berry`), EarthBrown 16/16, and no order violation. The archived `replay.py` gave the same totals. `git diff --check` was clean.

  ```sh
  python -B tests/abilitycure/offline_controls.py
  python -B tests/abilitycure/offline_controls.py --run build/abilitycure-rng/final/run
  python -B build/abilitycure-rng/order/rejudge.py
  python -B build/abilitycure-rng/final/replay.py . build/abilitycure-rng/final/run
  sha1sum -c build/abilitycure-rng/final/raw-logs.sha1
  git diff --check
  ```

  The previous judge and the outputs from before and after are in `build/abilitycure-rng/partial/`, ignored by Git. Mixed retail cable and wireless battles and physical hardware are still pending. The `link-*` cases exercise only the link guard.

- [x] **Multi-strike contact status** — Keep a contact Ability's status from leaking to the defender after a multi-hit move. **Reviewed 2026-12-27.**

  Cause: Static, Flame Body, Poison Point and Effect Spore put their status in `gBattleCommunication[MOVE_EFFECT_BYTE]` with `MOVE_EFFECT_AFFECTS_USER` and run `seteffectsecondary`. `SetMoveEffect` removes the "affects user" bit but leaves the status in the byte. A single-hit move runs its own `seteffectwithchance` before the contact Ability, so nothing reads the leftover. A multi-hit move runs move end, including contact Abilities, after every hit and `seteffectwithchance` after the loop (`BattleScript_MultiHitEnd`, `BattleScript_TripleKickEnd`). A later hit overwrites the byte, but after the last hit the leftover is read with no "affects user" bit, so it targets the defender. That command rolls `Random() % 100 <= chance`, which passes 1 time in 100 even for a move with 0% chance, so the glitch is rare. The last hit need not be the move's last planned hit: if Effect Spore puts the attacker to sleep, the loop ends early with the byte still set.

  Change (`EARTHBROWN` only, skipped when `BATTLE_TYPE_LINK` is set): in `Cmd_moveend` (`src/battle_script_commands.c`), at `MOVEEND_IMMUNITY_ABILITIES`, the state right after contact Abilities, a multi-hit move (`gMultiHitCounter != 0`) restores the byte from `gBattleScripting.multihitMoveEffect`. That is the value the loop itself copies before each hit: 0, or Twineedle's poison. No script, script timing, save, link packet or Pokémon data changes, and no `Random()` call is added. When the glitch would have fired, its message is gone and, for sleep, so is the `Random()` call for the defender's sleep turns.

  Also changed: `tests/multistrike/run.py`, `tests/multistrike/multistrike_test.lua` (new, using the stub from `tests/roamer/`), and a note in the [compatibility guide](earthbrown-compatibility.md).

  Exact reproduction: a level 30 Rattata uses Double Kick on a wild level 40 Pikachu (Static) that only knows Splash. Static's roll fails on hit 1 and passes on hit 2, and the final effect roll returns 0. Rattata is paralyzed by Static, then Pikachu is paralyzed too. Each case starts a new game with no save file. Setup calls game functions; the move runs from the ordinary battle menus. `gRngValue` is `0x5EED0001` before the Pokémon are created and `0x1234ABCD` before the battle starts. A breakpoint on `Random` then writes the seed for a chosen result, by calling function, during the player's move: no critical hit, full damage, accuracy passes, five hits for Fury Swipes, and the listed Ability and effect rolls. The handlers are not modified.

  Evidence (2026-12-27, mGBA 0.11.0): `rtk make earthbrown` passed and `rtk make compare_firered_rev1` reported `OK`. EarthBrown SHA-1 `eb7d17d5fca25533fa70b34df5fca766323d8470`; FireRed 1.1 `dd5945db9b930750cb39d00c84da8571feebf417`; pre-fix EarthBrown `ad96908418a076d2a3fd49a40beb0b423cfb642c` (`.gba` and `.elf` in `build/multistrike-test/prefix/`). Stock passed 14 of 14 cases and fixed EarthBrown 14 of 14. The pre-fix build passed 10 and failed the 4 leak cases, so the command exits with code 1.

  ```powershell
  rtk proxy python tests/multistrike/run.py --roms pokefirered_rev1 build/multistrike-test/prefix/pokeearthbrown pokeearthbrown
  ```

  Status is attacker / defender as the player's move finishes (`HandleAction_ActionFinished`). PAR is paralysis, SLP sleep, PSN poison.

  | Case | Hits | FireRed 1.1 (control) | Pre-fix EarthBrown | Fixed EarthBrown |
  | --- | --- | --- | --- | --- |
  | `double`: Double Kick, Static on the last hit | 2 | PAR / PAR | Fail: PAR / PAR | PAR / none |
  | `fury`: Fury Swipes, same | 5 | PAR / PAR | Fail: PAR / PAR | PAR / none |
  | `triple`: Triple Kick, same | 3 | PAR / PAR | Fail: PAR / PAR | PAR / none |
  | `spore-sleep`: Effect Spore sleeps the attacker on hit 1 | 1 | SLP / SLP | Fail: SLP / SLP | SLP / none |
  | `double-first`: Static on the first hit only | 2 | PAR / none | Pass | PAR / none |
  | `single`: Tackle, Static | 1 | PAR / none | Pass | PAR / none |
  | `no-static`: Double Kick, Static fails twice | 2 | none / none | Pass | none / none |
  | `synchronize`: Umbreon, so Synchronize returns the paralysis (final roll fails) | 2 | PAR / PAR | Pass | PAR / PAR |
  | `twineedle`: the move's own poison | 2 | none / PSN | Pass | none / PSN |
  | `link-double`, `link-fury` | 2, 5 | PAR / PAR | Pass | PAR / PAR |
  | `link-spore-sleep` | 1 | SLP / SLP | Pass | SLP / SLP |
  | `link-single` | 1 | PAR / none | Pass | PAR / none |
  | `link-twineedle` | 2 | none / PSN | Pass | none / PSN |

  Every case checks the hit count, the "Hit N time(s)!" message, the Ability message where one is expected, that the battle reaches its next action menu, and that the player can run. Against stock, the fixed build matched the HP at every hit and after the move. Its `Random()` callers during the move and its messages also matched, except that the four leak cases lack stock's one extra defender message (and `spore-sleep` its one sleep-turn `Random()` call).

  Link scope: the `link-*` cases set `BATTLE_TYPE_LINK` in a local mGBA battle only while the player's move runs its move-end and effect commands, and clear it before controller commands. They match stock in status, hit count, HP, messages, the pending effect byte and the `Random()` callers over the whole battle, so the retail leak is still there in link battles. No two-console battle was run.

  Untested:

  - [ ] Two-console cable and Wireless Adapter battles, including Union Room.
  - [ ] Physical hardware.
  - [ ] Flame Body and Poison Point, and Effect Spore's poison and paralysis (same code path, source inspection only).
  - [ ] The opposing Pokémon attacking, doubles, trainer battles, and multi-hit moves called by Metronome or Sleep Talk.

  The other regression suites were outside this focused run.

  Independent Codex review confirmed that the link guard precedes the effect-byte write. A fresh mGBA run passed all 14 cases on fixed EarthBrown and stock FireRed 1.1, including all five link-flagged cases. The archived pre-fix ROM reproduced all four targeted leaks. The Double Kick screenshots show that the attacker still receives Static's paralysis and that the defender's PAR icon is gone on the fixed ROM. `rtk make earthbrown` passed and `rtk make compare_firered_rev1` reported `OK`.

- [x] **Disobedience side effects** — Clear the selected move's pending effect and damage modifiers when a disobedient Pokémon uses another move. **Reviewed 2026-12-27.**

  Root cause: a move script can set things up before `attackcanceler`, and `attackcanceler` is where `IsMonDisobedient` runs. In its random-move branch (`src/battle_util.c`), the script jumps to `BattleScript_IgnoresAndUsesRandomMove` and then `jumptocalledmove`, which starts the replacement's script. That script sets only what its own move needs, so anything else the selected move set is still pending:

  | Left pending | Set before the check by, for example | Read by the replacement at |
  | --- | --- | --- |
  | `MOVE_EFFECT_BYTE` | `setmoveeffect`: Overheat, Superpower, recoil, Poison Sting | `seteffectwithchance` |
  | `gBattleScripting.dmgMultiplier` | Facade, Surf, Gust, Stomp, Revenge, SmellingSalt, Weather Ball | damage calculation |
  | `gDynamicBasePower` | Flail, Eruption | damage calculation |
  | `gBattleStruct->dynamicMoveType` | Weather Ball | damage and type calculation |
  | `HITMARKER_IGNORE_ON_AIR` | Gust, Twister, Thunder, Sky Uppercut | accuracy check |
  | `HITMARKER_IGNORE_UNDERWATER` | Surf, Whirlpool | accuracy check |

  `HITMARKER_IGNORE_UNDERGROUND` is only set after the check, so it cannot carry over. Effects marked `MOVE_EFFECT_CERTAIN` always apply; other side effects roll with the replacement's chance, which for Tackle's 0% still passes 1 time in 100. A replacement that sets the same item overwrites it, except that Eruption keeps a power already set.

  The other disobedience branches do not run a replacement. Loafing, hitting itself and ignoring orders while asleep end the action, and `HandleAction_ActionFinished` or the next action resets this state. Falling asleep sets its own effect first.

  Change (`EARTHBROWN` only): the random-move branch of `IsMonDisobedient` resets all six before returning: the effect byte, power and type to 0, the multiplier to 1, and both markers off. The replacement's script then sets its own. The function's existing `BATTLE_TYPE_LINK | BATTLE_TYPE_POKEDUDE` return comes first, so no new write can happen in a link battle. In the compiled function the mask test and branch are at `0x801d518`–`0x801d522`, and the new stores start at `0x801d6ea`. No save, ROM header, link packet or Pokémon data changes. Damage, hits and `Random()` calls after the redirect now follow the replacement alone.

  Also changed: `tests/disobedience/run.py` and `tests/disobedience/disobedience_test.lua` (new, using the stub from `tests/roamer/`), and a note in the [compatibility guide](earthbrown-compatibility.md).

  Exact reproduction: a level 30 Rattata with another Trainer's name (so it obeys like a traded Pokémon, with no badges) selects Overheat in slot 0; slot 1 holds Tackle. The foe is a level 40 Pidgey that only knows Splash. The obedience rolls return 255 (disobey), 0 (use another move) and 1 (slot 1). Rattata ignores orders, uses Tackle, and its Sp. Atk drops two stages. Each case starts a new game with no save file. Setup calls game functions; the move is selected from the ordinary battle menu. `gRngValue` is `0x5EED0001` before the Pokémon are created and `0x1234ABCD` before the battle starts. A breakpoint on `Random` then writes the seed for a chosen result, by calling function, during the player's move: the obedience rolls, no critical hit, full damage, accuracy passes, and an effect roll of 0. The handlers are not modified. The roll values are documented at the top of the Lua script.

  Weather and out-of-reach cases use a level 40 Persian foe, which is faster and uses Rain Dance, Fly or Dive first. Facade cases start with Rattata poisoned.

  Evidence (2026-12-27, mGBA 0.11.0): `rtk make earthbrown` passed and `rtk make compare_firered_rev1` reported `OK`. EarthBrown SHA-1 `16d5c065e431f99c188940ad155a0647bbc3fab0`; FireRed 1.1 `dd5945db9b930750cb39d00c84da8571feebf417`; pre-fix EarthBrown `eb7d17d5fca25533fa70b34df5fca766323d8470` (`.gba` and `.elf` in `build/disobedience-test/prefix/`). All 31 cases passed on all three ROMs, where a pass for stock and pre-fix means the leak appears in the ten leak cases. The `gust-tackle` case was also run against the intermediate build that cleared only the effect byte (SHA-1 `810336de69d3349c477ca53e4a0549ff42a88567`): it failed, with Tackle hitting the flying foe.

  ```powershell
  rtk proxy python tests/disobedience/run.py
  ```

  Results are read as the player's move finishes (`HandleAction_ActionFinished`).

  Leak cases. Each has a `ref-*` case that selects Splash, which leaves nothing pending, and reaches the same replacement.

  | Case: selected → action taken | FireRed 1.1 and pre-fix EarthBrown | Fixed EarthBrown (same as its `ref-*` case) |
  | --- | --- | --- |
  | `overheat-tackle`: Overheat → Tackle | attacker Sp. Atk −2 | no change |
  | `superpower-tackle`: Superpower → Tackle | attacker Attack −1, Defense −1 | no change |
  | `doubleedge-tackle`: Double-Edge → Tackle | attacker takes recoil | no recoil |
  | `poisonsting-tackle`: Poison Sting → Tackle | foe poisoned (effect roll forced to 0) | no status |
  | `flail-tackle`: Flail → Tackle | 13 damage, Flail's power | 21 damage |
  | `flail-eruption`: Flail → Eruption | 5 damage, Flail's power | 28 damage |
  | `facade-tackle`: Facade while poisoned → Tackle | 39 damage, doubled | 19 damage |
  | `gust-tackle`: Gust at a flying foe → Tackle | hits for 30 | misses |
  | `surf-tackle`: Surf at a diving foe → Tackle | hits for 30 | misses |
  | `weatherball-tackle`: Weather Ball in rain → Tackle | 12 damage, as a doubled Water move | 15 damage |

  Controls, identical on all three ROMs:

  | Case | Outcome |
  | --- | --- |
  | `obey-overheat`, `obey-poisonsting`, `obey-gust` | the selected move runs with its effect; Gust hits the flying foe |
  | `replace-superpower`, `replace-ember` | the replacement applies its own stat drops or burn |
  | `replace-flail`, `replace-facade`, `replace-gust`, `replace-weatherball` | the replacement keeps its own power, doubling, type and reach |
  | `loaf`, `self-hit`, `nap` | loafs, hurts itself or falls asleep; no other change |
  | `link-overheat`, `link-poisonsting`, `link-gust` | with the link flag set it obeys and uses the selected move |

  Every case checks the move announced and the foe's HP, every stat stage and status listed, both menus, and that the player can run. In each leak case the fixed build matched stock's `ref-*` run in state after the move (apart from the unused move's PP), state at both menus, messages and `Random()` callers over the whole battle, and stock's leak run differed from that reference. In the other cases it matched stock's state, messages and `Random()` callers over the whole battle; only the pending values at the redirect differ. The pre-fix build matched stock in every case.

  Link scope: the `link-*` cases set `BATTLE_TYPE_LINK` at entry to `IsMonDisobedient`, with the disobeying rolls still armed, and clear it before the next controller command. The function returns without an obedience roll, as on stock. These are emulator flag checks; no two-console battle was run.

  Untested:

  - [ ] Two-console cable and Wireless Adapter battles, including Union Room.
  - [ ] Physical hardware.
  - [ ] Stomp, Revenge, SmellingSalt, Twister, Thunder, Sky Uppercut and Whirlpool as the selected move (same state as the tested cases, source inspection only).
  - [ ] Ignoring orders while asleep with Snore or Sleep Talk selected (that branch is unchanged).
  - [ ] Doubles and trainer battles, and a replacement that is a two-turn, multi-hit or calling move.

  The other regression suites were outside this focused run.

  Independent Codex review rechecked all 93 archived mGBA logs against the harness assertions and verified the ROM hashes for each run. Fresh mGBA runs passed 18 cases per ROM, including the reference cases, the effect and damage modifier leaks, replacement effects, and the link flag controls for Overheat and Gust. Stock and pre-fix EarthBrown reproduced the expected leaks. The compiled link and Poké Dude guard returns before every new write. `rtk make earthbrown` passed and `rtk make compare_firered_rev1` reported `OK`.

- [x] **Lightning Rod vacant slot and other leftover Abilities** — Clear the fainted battler's Ability and held item when the normal cleanup is skipped. **Reviewed 2026-12-27.**

  Root cause: retail can leave a fainted battler's Ability and held item in its slot. `Cmd_getexp` clears both, but `HandleFaintedMonActions` skips that script when `givenExpMons` already has the bit for the battler's party index. Only foe faints set those bits, yet the test applies to both sides. So a player Pokémon whose party index matches a foe that already fainted keeps both, and `FaintClearSetData` does not clear them either. With no replacement, the slot is left with 0 HP, the absent flag and the old Ability. Several lookups search every slot for an Ability without testing HP, so it keeps working.

  The plain case does not reproduce: without that index match, and for any foe slot, the data is cleared before the next move (the `*-cleared`, `cleared-*` and `foe-vacant-*` cases below). Link, Trainer Tower, Battle Tower and e-Reader battles never set the bits, so by source inspection they cannot reach this state this way.

  What the leftover Ability did, each against a control where it was cleared:

  | Case | Leftover | FireRed 1.1 and pre-fix | Control, and fixed |
  | --- | --- | --- | --- |
  | `vacant-*`, `later-*`, `metronome-*` | Lightning Rod | the foe's Electric move is drawn into the empty slot | hits the living target |
  | `pressure`: foe uses Swift | Pressure | foe spends 2 PP | 1 PP |
  | `pressure-own`: the player's own Earthquake | Pressure | 2 PP | 1 PP |
  | `plus`: Minun uses Water Gun | Plus | 27 damage | 19 |
  | `airlock`: Water Gun in rain | Air Lock | 36 damage (no rain boost) | 52 |
  | `trap`: sleeping Chansey with Natural Cure | Shadow Tag | the foe's AI cannot switch it out | it switches |

  The leftover item had no effect that source inspection could find; retail clears it with the Ability on every other faint.

  Change (`EARTHBROWN` only, `HandleFaintedMonActions` in `src/battle_util.c`): when the test skips the script for a fainted battler that is not yet absent, clear its item and Ability, as the script would have. `BATTLE_TYPE_LINK` is tested first, so link battles keep the retail data. This replaces an earlier version of this fix that checked HP at the two Lightning Rod redirects; `src/battle_main.c` and `include/battle_util.h` are no longer changed. The party's held item, save data, ROM header, link packets and Pokémon data are untouched, and FireRed 1.1 builds are unaffected.

  Changed: `src/battle_util.c`, `tests/lightningrod/run.py` and `lightning_rod_test.lua` (new, using the stub from `tests/roamer/`), this file and the [compatibility guide](earthbrown-compatibility.md).

  Exact reproduction (`vacant-left`): the player has a level 20 Rhyhorn (Lightning Rod) in party slot 1 and a level 50 Starmie in slot 2, against a two Pokémon double battle of a level 5 Rattata (opposing left, Splash) and a level 10 Pidgey (opposing right, Thunderbolt).

  1. Starmie uses Water Gun on Rattata; Rhyhorn uses Splash. Pidgey's Thunderbolt is drawn to the living Rhyhorn.
  2. Starmie uses Water Gun on Rhyhorn, which faints with no replacement. Pidgey aimed Thunderbolt at Starmie.
  3. Stock: "RHYHORN's LIGHTNINGROD took the attack!", "It doesn't affect RHYHORN", and Starmie is unharmed.

  `vacant-right` mirrors the positions. The other leftover cases use the same two turns, with Ice Beam and a level 20 holder that has the Ability under test and a Charcoal, then show the effect in a third turn (`trap` uses a fourth). Their foes and moves are listed in `LEFTOVERS` in `lightning_rod_test.lua`.

  Fixture: a new game with no save file; the Twins Eli & Anne table entry is patched in the emulator's copy of the ROM to read the foe party from EWRAM. Setup calls game functions; the knockouts and moves come from the battle menus and the foes' own AI. `gRngValue` is `0x5EED0001` before the Pokémon are created and `0x1234ABCD` before the battle starts. A breakpoint on `Random` forces, for the whole battle, the foe's target, Metronome's Thunderbolt and its target, the sleeping foe's wish to switch, no critical hit, full damage, accuracy passes and no paralysis. The handlers are not modified.

  Evidence (2026-12-27, mGBA 0.11.0): `rtk make earthbrown` passed and `rtk make compare_firered_rev1` reported `OK`. FireRed 1.1 SHA-1 `dd5945db9b930750cb39d00c84da8571feebf417`; pre-fix EarthBrown `16d5c065e431f99c188940ad155a0647bbc3fab0` (`.gba` and `.elf` in `build/lightningrod-test/prefix/`); fixed EarthBrown `aa2934adfb75483672cf0a388144912e74f267ed` (kept in `build/lightningrod-test/fixed/`). Stock, pre-fix and fixed EarthBrown each passed 34 of 34 cases, where a pass for stock and pre-fix means the bug appears in the leftover cases.

  Other work in this folder rebuilt `pokeearthbrown.gba` partway through a run, so the fixed results come from a second run on that saved copy, judged against the same stock logs. The copy also contains the other changes present in the folder at that time.

  ```powershell
  rtk proxy python tests/lightningrod/run.py
  ```

  Lightning Rod cases. Battlers: 0 and 2 are the player's left and right, 1 and 3 the opposing left and right. "Slot" is the battler under test as the move starts on FireRed 1.1 (HP / Ability / absent flag; Ability 31 is Lightning Rod, 50 Run Away); on the fixed build a fainted player slot reads Ability 0. The `-right` case of a pair mirrors the battlers shown.

  | Case | Slot | Chosen | FireRed 1.1 and pre-fix: actual target, result | Fixed: actual target, result |
  | --- | --- | --- | --- | --- |
  | `vacant-left`, `-right`: faint and attack in one turn | 0: 0 / 31 / 1 | 2 | **0**, message, Starmie unharmed | 2, Starmie −6 |
  | `later-left`, `-right`: attack the turn after | 0: 0 / 31 / 1 | 2 | **0**, message, Starmie unharmed | 2, Starmie −6 |
  | `metronome-left`, `-right` (`GetMoveTarget`) | 0: 0 / 31 / 1 | Metronome | **0**, message, Starmie unharmed | 2, Starmie −6 |
  | `chosen-vacant`: foe aimed at the holder | 0: 0 / 31 / 1 | 0 | 2, Starmie −6 | same |
  | `tackle-left`: non-Electric move | 0: 0 / 31 / 1 | 2 | 2, Starmie −4 | same |
  | `plain-left`, `-right`: no Lightning Rod left | 0: 0 / 50 / 1 | 2 | 2, Starmie −6 | same |
  | `cleared-left`, `-right`: holder faints, no index match | 0: 0 / 0 / 1 | 2 | 2, Starmie −6 | same |
  | `living-left`, `-right`, `living-metronome` | 0: 64 or 62 / 31 / 0 | 2 or Metronome | 0, message, Rhyhorn immune | same |
  | `foe-vacant-left`, `-right`: player attacks an emptied foe side | 1: 0 / 0 / 1 | 3 | 3, foe −9 | same |
  | `foe-living-left`: living foe holder | 1: 36 / 31 / 0 | 3 | 1, message, Rhyhorn immune | same |

  Each Lightning Rod case also checks HP on all four battlers and plays one more full turn, in which Starmie takes damage on the fixed build and stays unharmed on stock while the leftover remains.

  Emulator link flag checks (not link play): `link-left`, `link-right`, `link-metronome-left`, `link-metronome-right`, `link-living-left` and `link-pressure` set `BATTLE_TYPE_LINK` while the holder's faint is handled; the Lightning Rod ones also set it as the Electric move starts. On the fixed build the leftover data stayed, as on stock: the move was redirected, or `pressure` took 2 PP. A real link battle cannot build this state by this path.

  Untested:

  - [ ] Two-console cable and Wireless Adapter battles, including Union Room.
  - [ ] Physical hardware.
  - [ ] Magnet Pull, Arena Trap, Cloud Nine and Minus (same lookups as cases above, not run separately).
  - [ ] The other leftover cases in the player's right slot.
  - [ ] Leftover data on a foe slot (no way to create it was found), and reviving a fainted partner.

  The other regression suites were outside this focused run.

  Independent Codex review verified the link, HP and absent checks in the compiled cleanup. The archived stock and pre-fix ROM hashes and logs matched all 34 expectations per ROM. The original fixed logs in `build/lightningrod-test/` included runs affected by the concurrent rebuild. A fresh run passed all 34 fixed cases against the verified stock controls, using a frozen copy of the newer checkout ROM and ELF (ROM SHA-1 `517fbe0388911b2f73a5ba6a991c46a2b375dea7`) and private emulator settings. All six link flag cases passed. The frozen stock ROM matched `firered_rev1.sha1`.

- [x] **Stale Special Defense in doubles** — Refresh the right-hand battler's Special Defense after leveling up. **Reviewed 2026-12-27.**

  Cause: after a level up, `Cmd_getexp` (`src/battle_script_commands.c`) copies the new party stats into the battle structure with one block per player position. Battler 0 (player's left) copies every stat. Battler 2 (player's right) copies Speed a second time where Special Defense belongs, so its Special Defense stays at the old value while the battle reads it. The party record is correct. The battler and party indices are correct too: each block tests `gBattlerPartyIndexes[n] == expGetterMonId`, so it follows whichever party slot holds that position. Only Special Defense is affected; level, HP, max HP, Attack, Defense, Speed and Sp. Atk matched the party record.

  Change (`EARTHBROWN` only): the existing `BUGFIX` branch, which copies Special Defense to battler 2, now also applies to EarthBrown. HP, stat stages and the level-up script are unchanged. No save, link packet or Pokémon record data changes.

  Changed: `src/battle_script_commands.c`, `tests/spdef/run.py` and `spdef_test.lua` (new, using the stub from `tests/roamer/`), this file and the [compatibility guide](earthbrown-compatibility.md).

  Link scope: `Cmd_getexp` skips to its end when `BATTLE_TYPE_LINK` is set (also Trainer Tower, Battle Tower, Safari and e-Reader battles), so link battles cannot reach the copy and no extra guard was added. In `link-right` the flag is set in a local mGBA battle while the faint is handled: no ROM gave Exp. Points or a level. No two-console battle was run.

  Evidence (mGBA 0.11.0, `tests/spdef/`): `rtk make earthbrown` passed and `rtk make compare_firered_rev1` reported `OK`. Other sessions were editing this tree, so the pre-fix and fixed EarthBrown ROMs were built from one private copy of it (including their unreviewed changes), differing only in this guard. They differ in 24 bytes, `0x08022446`–`0x0802245d`, inside `Cmd_getexp`. SHA-1: FireRed 1.1 `dd5945db9b930750cb39d00c84da8571feebf417`, pre-fix `4492e1e6da66852ae8725978abe240f56c3a7f00`, fixed `277dfd2622a39be9e5b8a5de0e640c94649faa37`. All six cases passed on all three, where a pass for stock and pre-fix means the stale value appears in `level-right`. A second run, with the fixed ROM replaced by a build of the live checkout (SHA-1 `517fbe0388911b2f73a5ba6a991c46a2b375dea7`), also passed every case.

  ```powershell
  rtk proxy python tests/spdef/run.py --mgba build/spdef-test/mgba/mGBA.exe --stock build/spdef-test/stock/pokefirered_rev1 --prefix build/spdef-test/prefix/pokeearthbrown --fixed build/spdef-test/fixed/pokeearthbrown
  ```

  Each case starts a new game with no save file. The leveler is a Hypno and its partner a level 70 Machamp, against a trainer's level 70 Chansey (battler 1, knocked out) and level 18 Jolteon (battler 3, BubbleBeam). Setup calls game functions and patches the Twins' table entry in the emulator's copy of the ROM; moves come from the battle menus. In `level-left` and `level-right`, Jolteon attacks once before Amnesia, once after it, and once after the level up. No critical hit, full damage and no added effect are forced. The knockout gives each doubles Pokémon 1,912 Exp. Points (3,825 in singles; none in `link-right`). `build/spdef-test/mgba/` is a private copy of `C:\mGBA-0.11.0`, so that concurrent harnesses do not share `qt.ini`.

  `level-right`: battler 2, party slot 1, Hypno level 10 → 14.

  | Value | Before | After: party, all ROMs | After: battle, FireRed 1.1 and pre-fix | After: battle, fixed |
  | --- | --- | --- | --- | --- |
  | HP / max HP | 18 / 38 | 19 / 50 | 19 / 50 | 19 / 50 |
  | Attack, Defense | 23, 19 | 30, 24 | 30, 24 | 30, 24 |
  | Speed, Sp. Atk | 19, 18 | 25, 24 | 25, 24 | 25, 24 |
  | **Sp. Def** | **28** | **37** | **28 (stale)** | **37** |
  | BubbleBeam after the level up (Amnesia +2) | 11 damage before it | — | 11 damage | 8 damage |

  The stale value was still there at the next two action menus. The partner (battler 0, Machamp) was 215 / 215 HP, 198 Atk, 120 Def, 100 Speed, 98 Sp. Atk, 145 Sp. Def before and after, in party and battle data.

  `level-left`, identical on all three ROMs: battler 0, party slot 0, Hypno level 10 → 14.

  | Value | Before | After: party and battle |
  | --- | --- | --- |
  | HP / max HP | 20 / 38 | 21 / 49 |
  | Attack, Defense | 21, 19 | 27, 25 |
  | Speed, Sp. Atk, Sp. Def | 21, 20, 31 | 27, 26, 41 |
  | BubbleBeam damage with Amnesia | 10 | 8 |

  The partner (battler 2) stayed at 206 / 206 HP, 174 Atk, 130 Def, 103 Speed, 112 Sp. Atk, 149 Sp. Def.

  Controls, identical on all three ROMs:

  | Case | Outcome |
  | --- | --- |
  | `nolevel-left`, `nolevel-right` | level 30 Hypno gains the Exp. Points without leveling; Sp. Def stays 83 (left) and 74 (right) |
  | `singles-level` | level 10 → 16; Sp. Def 31 → 46 in party and battle, and the next BubbleBeam reads 46 |
  | `link-right` | no Exp. Points or level; Sp. Def stays 28 |

  In `level-left` and `level-right` the Sp. Def stage from Amnesia (+2) was unchanged across the level up. Every level-up case raised HP by the max HP gained, and every attack's damage matched the battle formula for the Sp. Def it read.

  Untested:

  - [ ] Two-console cable and Wireless Adapter battles, including Union Room.
  - [ ] Physical hardware.
  - [ ] A level up after switching, where the position holds a party slot other than 0 or 1.
  - [ ] A transformed battler 2 that levels up. By source inspection its copied Sp. Def is now replaced by its own party value, as its other stats already are and as battler 0's are.

  The other regression suites were outside this focused run.

  Independent Codex review reran all six mGBA cases on each of the three archived ROMs with private emulator settings. All 18 passed. On stock and pre-fix EarthBrown, right-hand Hypno's battle Special Defense stayed at 28 after the party stat reached 37, and the next BubbleBeam dealt 11 damage. The fixed ROM used 37 and took 8 damage. The private EarthBrown ROMs differ by 24 bytes inside `Cmd_getexp`, and the stock ROM matches `firered_rev1.sha1`. The emulator link flag prevented experience gain on all three ROMs.

- [x] **Icefall Cave cracked ice** — Review interrupted ice movement and verify navigation after encounters. **Reviewed and closed as not reproduced (2026-12-27).**

  Result: no tested sequence left a tile, flag or player position wrong after a wild battle, on FireRed 1.1 or EarthBrown. The investigation produced an emulator regression suite and no game code changes.

  How the puzzle works (1F only):

  - The nine thin tiles are (8,3), (10,5), (15,5), (8,9), (9,9), (16,9), (8,10), (9,10) and (8,14). They match `sIcefallCaveIceCoords`; entry `i` sets temp flag `i + 1`.
  - `IcefallCaveIcePerStepCallback` (`src/field_tasks.c`) sees the new destination tile as a step starts, waits, then writes cracked (`0x35A`) or hole (`0x35B`). A hole sets `VAR_TEMP_1`, and the map's frame script drops the player to the same coordinates on B1F.
  - A wild encounter is checked only when a step or turn ends. Returning from battle runs `ResumeMap`, which creates a new task. `setstepcallback` records the current position without acting on it. The map grid stays in RAM; after loading a save, `SetIcefallCaveCrackedIceMetatiles` redraws cracked tiles from the flags. Warping out clears the flags.

  Timing seen in the traces, stepping onto thin ice:

  | Movement | Frames per tile | Crack and encounter |
  | --- | --- | --- |
  | Walk | 16 | Crack written 6 frames into the step, well before the step ends |
  | Run | 8 | Crack written at 6 frames; battle starts at 10 |
  | Bicycle | 6 | From a standstill, the encounter check can run while the crack is still pending. The task keeps running through the battle transition and writes it before tasks are reset (79 frames later in that trace). The tile is cracked on return |

  Stepping onto cracked ice, the fall script locks the controls 7 frames into the step, before the step ends (the Bicycle rides cracked ice at running speed). An armed encounter did not start on that step when walking, running or cycling.

  Fixture (`tests/icefall/`): each case starts a new game with no save file. Setup calls game functions: Pokédex-menu and Running Shoes flags, a level 100 Mewtwo with Psychic, and `SetWarpDestination`/`DoWarp` to 1F. Bicycle cases add and register the Bicycle, then press SELECT. All movement is held buttons. Encounters use the game's own check; breakpoints choose only its rolls (`Random()` calls from `wild_encounter.c` and that file's private rate roll), failing them normally and passing them when a case arms an encounter. No game code is patched. To run from a battle: RIGHT, DOWN, A.

  Inputs are listed from the start tile. "Armed" means the encounter passes at the end of that step. "Fall" means the player reaches B1F at the same coordinates and can walk there.

  | Case | Start and inputs |
  | --- | --- |
  | `control` | (7,3): RIGHT (crack), LEFT, RIGHT (fall) |
  | `walk-`, `run-`, `bike-`, `win-encounter` | (7,3): RIGHT armed (B held for run), run or win, LEFT, RIGHT (fall) |
  | `held-through-battle` | (8,5): UP, UP armed and held, run, hold LEFT before the field returns, RIGHT (fall) |
  | `after-ice-encounter` | (7,3): RIGHT, LEFT armed, run, RIGHT (fall) |
  | `before-ice-encounter` | (8,4): LEFT, UP armed, run, RIGHT, LEFT, RIGHT (fall) |
  | `turn-encounter` | (7,3): RIGHT, arm, tap UP into the wall, run, LEFT, RIGHT (fall) |
  | `break-armed-walk`, `-run`, `-bike` | (7,3): RIGHT, LEFT, RIGHT armed: no battle, fall |
  | `break-held-bike` | (7,9): RIGHT, LEFT, RIGHT held: falls at (8,9) |
  | `two-walk`, `-run`, `-bike` | (7,9): hold RIGHT to (10,9), last step armed, run: both tiles cracked, LEFT (fall) |
  | `menu-after-step` | (7,3): RIGHT, START as soon as accepted, open the party, close, LEFT, RIGHT (fall) |
  | `repel-wore-off` | (7,3): Repel count 1, RIGHT, dismiss the message, LEFT, RIGHT (fall) |
  | `exit-reentry` | (14,5): RIGHT armed, run; LEFT, UP, LEFT, UP, LEFT down the ladder; LEFT, RIGHT back up: all ice thin, flags clear; RIGHT, DOWN, RIGHT, DOWN, RIGHT, LEFT, RIGHT (fall) |
  | `save-reload` | (7,3): RIGHT armed, run, save from the START menu on the cracked tile; new mGBA process, Continue, LEFT, RIGHT (fall) |
  | `save-reload-off` | Same, but LEFT before saving; after Continue, RIGHT (fall) |

  Evidence (2026-12-27, mGBA 0.11.0): `rtk make earthbrown` passed and `rtk make compare_firered_rev1` reported `OK`. All 21 cases passed on FireRed 1.1 (`dd5945db9b930750cb39d00c84da8571feebf417`) and on EarthBrown (`517fbe0388911b2f73a5ba6a991c46a2b375dea7`, which also holds other changes in progress in this tree; copy in `build/icefall-test/current/`). The first 20 cases also passed on an earlier EarthBrown build (`7dfea150e9445f61f7bab015c3651744e71383d2`, in `build/icefall-test/prefix/`).

  ```powershell
  rtk proxy python tests/icefall/run.py
  ```

  Untested:

  - [ ] Walking the thin tiles at (10,5), (16,9), (8,10), (9,10) and (8,14).
  - [ ] Egg hatching, field poison, roaming encounters and captures on the ice.
  - [ ] Saving on B1F after a fall, Quest Log playback, LeafGreen and physical hardware.

  Independent Codex review verified the ROM hashes and completion logs for all 62 archived cases. A focused rerun passed 13 cases across the three ROMs, including the Bicycle timing, the fall with an encounter armed, held input, and save/reload on and beside the cracked tile. The Bicycle trace shows the task finish the pending crack before the task reset, and the screenshots show the cracked tile on return and the player landing on B1F. Stock FireRed 1.1 matched the repository checksum.

  Reopen if the interruption appears in play. Record the floor, tile, movement mode and what interrupted the step.

- [x] **Four Island Day Care fence** — Recover a player sealed behind the Day Care Man. **Defensive fix reviewed 2026-12-27. No ordinary play was found that reaches the trap.**

  Position: the fenced pen beside the Day Care (rows 6–10, and the tiles (10,11), (10,12), (15,11), (16,11), (15,12), (16,12)) has one way in, the gate tile (16,13). Its other neighbours, (15,13) and (17,13), are fence. The man normally stands on the gate. With `FLAG_PENDING_DAYCARE_EGG` set, a map load moves him one tile south to (16,14) (`FourIsland_EventScript_TrySetDayCareManPos`). A player on (16,13) or in the pen then has him or the fence on every side.

  Trigger: the script moves him without looking at where the player is, so the trap needs a map load with the player on (16,14) or already behind it. Source inspection found no way to do that in play:

  - No warp or heal location in Four Island lands there, and the map has no connections.
  - An Egg that becomes ready while the player is on the map does not move him, and neither does continuing a save.
  - With him on (16,14), the gate tile cannot be reached from outside.

  The trapped state was produced only by loading the map with the player on (16,14) through a game function. Stock and pre-fix EarthBrown then let the player walk north, after which every direction out was blocked: 56 tiles explored with button input, none leading south of the gate. Stock and pre-fix saves made there stay trapped. Fly or Teleport should still work from the pen (source inspection, not tested).

  Change (`EARTHBROWN` only): `FreePlayerFromFourIslandDayCare` (`src/overworld.c`) runs after the map's transition script and when a save is continued. If the player is in the pen, or is on (16,13) or (16,14) while the man is stepped forward, he waits at (15,14) until the next map load. Otherwise nothing changes, so he still steps forward for an Egg. No map data, script, save layout, link or Pokémon record changes; the only value written is his existing saved template position.

  Recovery: continuing a save made behind him frees the player at once. The player walks out, and after re-entering the map the man is back on (16,14) or (16,13) as usual.

  Evidence (2026-12-27, mGBA 0.11.0, `tests/daycarefence/run.py`): `rtk make earthbrown` passed and `rtk make compare_firered_rev1` reported `OK`. Other sessions were editing the tree, so the comparison builds came from one private snapshot: pre-fix EarthBrown `31978adbaa5c8b0aca96e5ca4bcc8c6bb7f2fde0`, and fixed `97efccc3427897957257608989de2cedb9098cd6`, which differs only by this change. FireRed 1.1 `dd5945db9b930750cb39d00c84da8571feebf417`. The suite passed 22 of 22 with the snapshot pair, and again with the main-tree build `517fbe0388911b2f73a5ba6a991c46a2b375dea7`, which also holds other pending changes.

  ```powershell
  rtk proxy python tests/daycarefence/run.py --stock build/daycarefence-test/stock/pokefirered_rev1 --fixed build/daycarefence-test/main/pokeearthbrown
  ```

  Each build started a new game with no save file, deposited a Ditto and a Rattata through the Day Care woman, produced the Egg by walking and saved from the Start menu. Game functions only set up the party, reached Four Island and loaded the forced positions.

  | Check | FireRed 1.1 (control) and pre-fix | Fixed EarthBrown |
  | --- | --- | --- |
  | Egg ready, map reloaded: push at him from three sides, try the fence | All blocked, gate and pen unreachable | Same |
  | Take the Egg, check on the two Pokémon, withdraw one, re-enter by the Day Care and Pokémon Center doors | Normal; he returns to (16,13) | Same |
  | Save in front of him before he moves, continue | He stays on (16,13) | Same, also from stock and pre-fix saves |
  | Map loaded with the player on (16,14) | Trapped behind him | He waits at (15,14); player walks out |
  | Save made behind him, continued | Still trapped | Freed, from stock, pre-fix and fixed saves; save and reload again normal |
  | Map load on each of 91 walkable tiles around the fence, with and without an Egg | He never moves aside | Aside on the 55 pen tiles; with an Egg also on (16,13) and (16,14) |

  Every continue in these runs played the Quest Log recap first (`CB2_EnterFieldFromQuestLog`). A continue with no recap (`CB2_ContinueSavedGame`) makes the same call (source inspection only).

  Untested:

  - [ ] A continue with no Quest Log recap.
  - [ ] Fly or Teleport out of the pen.
  - [ ] Physical hardware, link play and Pal Park.

  `run.py` swaps the autorun entry in mGBA's `qt.ini`; when another test is running, pass `--mgba` a private copy of the mGBA folder. The other regression suites were outside this focused run.

  Independent Codex review verified the ROM hashes and rechecked all 44 archived results from the two completed runs. Fresh mGBA checks covered Egg generation and normal Day Care visits on all three ROMs. Stock reproduced the forced trap. The archived main-tree build passed fresh checks for the forced map load and for continuing a trapped stock save, with the player walking out in both cases. Both Continue paths reach the guard by source inspection. FireRed 1.1 matched the repository checksum.

- [x] **Fishing-area lookup bounds** — Use the 10-slot fishing table bound for the Pokédex Area screen. **Reviewed 2026-12-27.**

  Table and bound: `IsSpeciesOnMap` (`src/wild_pokemon_area.c`) scans `fishingMonsInfo->wildPokemon` (the `<map>_FishingMons[]` arrays generated from `wild_encounters.json`) with `LAND_WILD_COUNT` (12). The arrays hold `FISH_WILD_COUNT` (10) slots. One array serves all rods (old 0–1, good 2–4, super 5–9), so the Pokédex has a single lookup for them.

  Why no species or location is affected: the template emits each array directly before its `FishingMonsInfo` struct. Slot 10's species is that struct's zero padding (`SPECIES_NONE`). Slot 11's is the upper half of the array's own ROM pointer (`0x083C`, not a species). All 50 fishing headers were read from stock FireRed 1.0 and 1.1 and from EarthBrown before and after the change: every one is adjacent and reads `0x0000` and `0x083C`. So the requested retail reproduction does not exist. LeafGreen uses the same template but was not built.

  Change (`EARTHBROWN` only): the existing `BUGFIX` branch, which passes `FISH_WILD_COUNT`, now also applies to EarthBrown. No data, save, link or Pokémon record changes. Header order, markers, Sevii unlock checks and the absence of deduplication are unchanged (a species gets one marker per matching map, so IDs repeat).

  Evidence (mGBA 0.11.0, `tests/fishingarea/`): `rtk make earthbrown` passed and `rtk make compare_firered_rev1` reported `OK`. Other sessions were editing this tree, so the two EarthBrown ROMs were built from one private copy of it (including their unreviewed changes), differing only in this guard. They differ in one byte: the fishing scan count at `0x0813d32c`, 12 → 10. SHA-1: before `57711e8161ab0c4b3173560be04e6ab019a3f8d7`, fixed `277dfd2622a39be9e5b8a5de0e640c94649faa37`, FireRed 1.1 `dd5945db9b930750cb39d00c84da8571feebf417`. All 54 cases passed.

  ```powershell
  rtk proxy python tests/fishingarea/run.py --mgba build/fishingarea-test/mgba/mGBA.exe --roms pokefirered_rev1 build/fishingarea-test/prefix/pokeearthbrown build/fishingarea-test/fixed/pokeearthbrown
  ```

  `build/fishingarea-test/mgba/` is a private copy of `C:\mGBA-0.11.0`, so that concurrent harnesses do not share `qt.ini`. Each run starts a new game with no save file. Setup calls game functions to set Pokédex entries and flags; the start menu, Pokédex and Area screen use button presses. Expected areas are derived in Python from `wild_encounters.json`, the map JSON and the C area tables. Each case checks the area IDs passed to `GetAreaMarkerSubsprite`, the marker positions in memory, the scanned slot count, and the same result after closing and reopening the screen. Results and screenshots are under `build/fishingarea-test/`.

  Area IDs, identical on all three ROMs. "Locked" is a new game; "Sevii" sets all seven island flags.

  | Species (case) | Locked | Sevii |
  | --- | --- | --- |
  | `DRAGONAIR` (slot 9, the last) | 44 ×4 (Safari Zone) | same |
  | `MAGIKARP` (slot 0, the first) | 30 markers | 50 markers |
  | `KRABBY` (good rod) | 17 markers | same |
  | `SHELLDER` (super rod) | 6, 1, 6, 9 | 6, 74, 1, 6, 9, 48, 52 |
  | `QWILFISH` (Sevii only) | none | 60–66, 68, 71 |
  | `PIDGEY` (land control) | 13 markers | 16 markers |
  | `TENTACOOL` (surf control) | 15 markers | 30 markers |
  | `BULBASAUR` (no location) | none, Area Unknown | same |

  Maximum slots passed to the lookup: 12 on FireRed 1.1 and pre-fix EarthBrown, 10 on the fixed build. A match can end the search earlier.

  Synthetic check, **not retail data**: a copy of each ROM has slot 10 of Pallet Town's array (the struct padding) set to Bulbasaur. FireRed 1.1 and pre-fix EarthBrown then mark Pallet Town (area 1); the fixed build shows Area Unknown. Magikarp is unchanged on all three.

  Untested: physical hardware. Link play and Pal Park were not run; this code only draws the Pokédex map.

  Independent Codex review walked all 50 fishing headers per ROM in FireRed 1.0, FireRed 1.1 and the EarthBrown comparison pair. Both extra reads were outside the supported species values in those builds, so ordinary encounter data showed no incorrect marker. The EarthBrown ROMs differ by one byte at the lookup bound, and stock FireRed 1.1 matched the repository checksum. Fresh mGBA runs passed all 54 checks across the three ROMs, including closing and reopening the Area screen and the deliberately modified Bulbasaur test.

  **Encounter merge follow-up reviewed 2026-12-27.** The regression now derives
  current EarthBrown areas from the selected encounter overrides and adds Staryu
  and Remoraid. All 66 species verdicts passed across nine jobs, including
  close/reopen checks. Staryu appears in Vermilion City (6) and Cinnabar Island
  (9); Remoraid appears in Resort Gorgeous (60), Water Labyrinth (61), and
  Tanoby Ruins (71) only after the Sevii unlock. Stock and pre-fix controls
  retain retail locations. The fresh run used a private copy with the proposed
  EWRAM mailbox relocation; the EWRAM audit remains a separate change.

- [x] **Foresight AI** — Score Foresight using the target's typing and evasion. **Reviewed 2026-12-27.**

  **Incorrect operands.** `AI_CV_Foresight` (`data/battle_ai_scripts.s`) should read the target: Foresight lets Normal and Fighting moves hit a Ghost, and makes accuracy ignore the target's evasion. It read the AI's own state in all three places: `get_user_type1`, `get_user_type2` and `if_stat_level_more_than AI_USER, STAT_EVASION, 8`.

  **Fix.** Under `EARTHBROWN` the three reads use the target. Thresholds, scores, rolls, the `AI_CBM_Foresight` check (which already read the target), tie-breaking and move execution are unchanged. The `.ifdef` needs the Makefile's `--defsym EARTHBROWN=1`, added with the Facade fix. A pre-fix build of the same sources differs from the fixed ROM in exactly three bytes: `0x081DBA14` `01`→`00`, `0x081DBA1C` `03`→`02`, `0x081DBA24` `01`→`00`.

  **Link play.** No link mode reaches this rule: only `InitSinglePlayerBtlControllers` installs the AI controller, so no separate retail path is needed. Single-player AI battles do change, including their RNG use: the rule's zero to two rolls now depend on the target.

  **Expected score.** From 100: −2 unless the battler read is a Ghost or has evasion above stage 8. Otherwise +2 if the roll is 80 or more (a Ghost needs two such rolls), else no change. An already identified target takes a further −10.

  **Regression.** `tests/foresight/run.py` fights a real trainer battle per case, with AI flags 7 (`CHECK_BAD_MOVE`, `CHECK_VIABILITY`, `TRY_TO_FAINT`). The foes are level 30 Raticate (Gastly in one case) with Tackle, Foresight and Splash; the player has level 50 Snorlax (Haunter in one case) with Splash and Double Team. Youngster Ben is used for singles, the Twins for doubles. Controlled rolls: the doubles target, Foresight's rolls (200, or 0 in the low-roll cases), tie-break to the first best move, accurate, no critical hit, full damage. It records the operand and battler each command reads, the three scores before final selection, and the move run. Injected cases write types, evasion and the identified flag as the AI starts to decide.

  | Case (state set) | Foresight, stock 1.1 and pre-fix | Foresight, fixed |
  | --- | --- | --- |
  | none | 98 | 98 |
  | target Ghost (type 1 or 2), or target evasion 9 | **98** | 102, chosen |
  | same, low roll | **98** | 100 |
  | target evasion 8 | 98 | 98 |
  | user Ghost (type 1 or 2), or user evasion 9 (control) | **102, chosen** | 98 |
  | user evasion 8 | 98 | 98 |
  | user and target Ghost | 102 | 102 |
  | target identified, not a Ghost | 88 | 88 |
  | target identified Ghost | **88** | 92 |

  Bold scores disagree with the move's effect. The unrelated moves scored the same on all three ROMs: Splash 100, Tackle 100 (90 against an unidentified Ghost). Foresight was also chosen when it tied Splash at 100.

  Doubles (eight cases, both AI battlers): the fixed build followed the Ghost type or evasion of whichever player battler that AI picked, on either flank, and ignored the partner's. Stock and pre-fix followed each AI battler's own state.

  Without any injection:

  | Case | Stock 1.1 and pre-fix | Fixed |
  | --- | --- | --- |
  | Player Haunter, two turns | 98 both turns; Splash; player HP 111, 111 | 102, then 92; Foresight, then Tackle hits (HP 111 → 95) |
  | Player uses Double Team three times, five turns | 98 every turn | 98, 98, 98, then 102 at stage 9 (Foresight runs), then 92 |
  | AI Gastly against Snorlax | 102; Foresight runs | 98; Tackle |

  Whenever Foresight ran against an unidentified target, the "identified" message appeared and the target's flag was set.

  Results (2026-12-27, mGBA 0.11.0): `rtk make earthbrown` passed (15,403,808 bytes linked) and `rtk make compare_firered_rev1` reported `OK`. All 25 cases met expectations on each ROM, both on the matched pair and again with the current tree's EarthBrown build; for stock and pre-fix that means showing the old behavior. Judged as the fixed build, the pre-fix ROM failed all three cases tried. SHA-1: FireRed 1.1 `dd5945db9b930750cb39d00c84da8571feebf417`; pre-fix `31978adbaa5c8b0aca96e5ca4bcc8c6bb7f2fde0`; matched fixed `f495083e333f3ee616d737dde9d4e2d39a162952`; current tree `277dfd2622a39be9e5b8a5de0e640c94649faa37`.

  Commands (PowerShell, MSYS2 on `PATH`):

  ```powershell
  rtk make earthbrown
  rtk make compare_firered_rev1
  rtk proxy python tests/foresight/run.py
  ```

  The matched pair was built from a private copy of the source tree, and mGBA runs from private copies of its folder, because other work was building and testing here. Both builds included the other in-progress changes present on 2026-12-27. The runner looks for the pre-fix ROM in `build/foresight-test/prefix/`.

  Untested:

  - [ ] Physical hardware.
  - [ ] Trainer Tower, e-Reader and Battle Tower battles, which force these same AI flags.
  - [ ] Two-console link play. The changed script is not used there.
  - [ ] Pal Park. No save or Pokémon data changes.
  - [ ] Other regression suites.

  Independent Codex review verified the three changed operand bytes and stock FireRed 1.1's checksum. All 30 fresh mGBA runs passed on the matched ROMs, including both type reads, evasion, doubles target selection and the Haunter battle. The saved stock and pre-fix logs each passed all 25 checks. The deliberate negative run had replaced three fixed-case logs with pre-fix results that correctly failed the fixed expectations. Fresh runs of those three cases on the recorded fixed build passed, alongside its 22 verified archived cases. The assembler's `EARTHBROWN` symbol is required for this fix.

- [x] **Facade AI** — Score Facade using the user's status. **Reviewed 2026-12-27.**

  **Incorrect check.** `AI_CV_Facade` (`data/battle_ai_scripts.s`) read `AI_TARGET`'s status. The move doubles on the *user's* status: `BattleScript_EffectFacade` uses `jumpifstatus BS_ATTACKER`. Both use the same mask (poison, toxic, burn, paralysis), so only the battler was wrong.

  **Fix.** Under `EARTHBROWN` the rule reads `AI_USER`. The Makefile now passes `--defsym EARTHBROWN=1` to the assembler, because `data/*.s` does not get `CPPFLAGS`. Damage, other score rules, tie-breaking and link code are unchanged; link battles do not run the trainer AI. A pre-fix build of the same sources differs from the fixed ROM by one byte (offset `0x1DBDA1`, `00` to `01`).

  **Regression.** `tests/facade/run.py` plays one trainer battle per ROM, one case per turn, with the decision made through `BattleAI_ChooseMoveOrAction`. The foe is a level 40 Zigzagoon with Facade and Mega Kick, against a level 50 Lapras using Splash. Statuses, move order and AI flags are written as the decision starts, and HP and PP are restored. Controlled rolls: simulated damage 100%, chosen tie-break index, no critical hit, full damage, accurate, no full paralysis or thaw. Each of 16 status pairs runs three ways:

  | Mode | AI flags | Moves | Ties go to |
  | --- | --- | --- | --- |
  | `viability` | 2 (`CHECK_VIABILITY`) | Mega Kick, Facade | Mega Kick, so Facade is chosen only when its point decides |
  | `full` | 7 (ordinary trainer flags) | Facade, Mega Kick | Facade |
  | `exec` | 2 | Mega Kick, Facade | Facade, so it always runs |

  Facade's score in `viability` / `full` (Mega Kick scored 100 in every case):

  | User / target | Stock 1.1 and pre-fix | Fixed | Damage multiplier if Facade runs |
  | --- | --- | --- | --- |
  | healthy / healthy | 100 / 99 | 100 / 99 | 1 |
  | healthy / poison, burn, paralysis, toxic | **101 / 100** | 100 / 99 | 1 |
  | poison, burn, paralysis, toxic / healthy | **100 / 99** | 101 / 100 | 2 |
  | poison / sleep, burn / freeze, paralysis / sleep | **100 / 99** | 101 / 100 | 2 |
  | sleep, freeze / healthy | 100 / 99 | 100 / 99 | move does not run |
  | sleep / burn, freeze / paralysis | **101 / 100** | 100 / 99 | move does not run |

  Bold scores disagree with the move's condition. Where Facade scored 101 (`viability`) or at least 100 (`full`) the trainer chose it; otherwise it chose Mega Kick. Sleep and freeze are scoring controls only: the AI still picks a move, which then does not execute. All 48 cases met expectations on each of the three ROMs; for stock and pre-fix that means showing the old behavior.

  Commands (PowerShell, MSYS2 on `PATH`):

  ```powershell
  rtk make earthbrown
  rtk make compare_firered_rev1
  rtk proxy python tests/facade/run.py
  ```

  Both builds and the run used a private copy of the source tree and of mGBA, because other work was building and testing in this folder. That copy included the other in-progress changes present on 2026-12-27. `compare_firered_rev1` passed; EarthBrown linked 15,403,808 bytes. SHA-1: fixed `f495083e…`, pre-fix `aab8adf7…`.

  Untested:

  - [ ] Physical hardware.
  - [ ] Double battles, and battle types that force their own AI flags (Trainer Tower, e-Reader, Battle Tower).
  - [ ] Two-console link play. The changed script is not used there.
  - [ ] Other regression suites.

  Seen during testing, not changed: AI damage estimates leave out Facade's doubling, so `TRY_TO_FAINT` still treats it as a 70-power move.

  Independent Codex review reran the full matrix on the archived ROM and ELF pairs with private mGBA settings. All 48 cases passed on each ROM. Both controls failed 39 cases when judged against the corrected behavior. The EarthBrown ROMs differ by a single battler operand byte, and the stock ROM matches `firered_rev1.sha1`. The review used the archived builds because other sessions had been rebuilding the shared checkout.

- [x] **Weather AI** — Clear the AI's weather result in clear conditions and account for weather suppression when scoring the healing moves. **Reviewed 2026-12-27.**

  **Cause.** `Cmd_get_weather` (`src/battle_ai_script_commands.c`) stores a result only when a weather is set. In clear weather, the next `if_equal` reads whatever an earlier command left behind. That is usually the *target's* Ability, fetched by `CHECK_BAD_MOVE`: Stench (1) reads as rain, Drizzle (2) as sandstorm, Speed Boost (3) as hail, and no Ability (0) would read as sun. In the Rain Dance rule, a slower user's own Ability is left there instead. Separately, the healing rules ignore Cloud Nine and Air Lock, which the moves obey.

  **Battler operands.** No rule names the wrong battler. Rain Dance reads the user's speed, HP and Ability (the AI reads its own Ability from the battler, without guessing); Sunny Day and Hail read the user's HP; healing reads the user's HP and the target's speed. The dependence on the target came only from the leftover value.

  **Fix** (`EARTHBROWN` only, C only). `get_weather` starts from a "no weather" result. For Morning Sun, Synthesis and Moonlight it also returns that when `WEATHER_HAS_EFFECT` is false. No script, move mechanic, tie resolution, save or Pokémon data changes.

  **Rules compared with the engine.**

  | Rule | Move behavior | Error |
  | --- | --- | --- |
  | Bad-move −8: Rain Dance, Sunny Day, Sandstorm, Hail | fails if that weather is set, Cloud Nine or not | clear weather only |
  | +1 to replace another weather: Rain Dance, Sunny Day, Hail | sets the new weather | clear weather only |
  | −2: Morning Sun, Synthesis, Moonlight | heals 1/2 if clear or suppressed, 2/3 in sun, else 1/4 | clear weather and suppression |
  | Semi-invulnerable weather typing | — | never ran; see **Move-history AI** below |

  **Link play.** No link battle runs these scripts: only `OpponentHandleChooseMove` uses them, and only `InitSinglePlayerBtlControllers` installs that controller. No separate retail path is needed. Trainer Tower, Battle Tower and e-Reader battles use the same AI and do change.

  **Regression.** `tests/weatherai/run.py` with `weather_ai_test.lua`. Each ROM starts a new game with no save file. Setup calls game functions and patches a trainer's table entry in the emulator's copy of the ROM: AI flags 7 (`CHECK_BAD_MOVE`, `CHECK_VIABILITY`, `TRY_TO_FAINT`), no items. Singles is player battler 0 against AI battler 1 (Youngster Ben); doubles is 0 and 2 against 1 and 3 (the Twins).

  - Fixture rows load one savestate taken before the AI decides, write weather, species, Ability, types, HP, speed and moves as `BattleAI_SetupAIData` is entered, and read the scores of the normal decision.
  - `engine-*` rows let the turn play out to check the move itself.
  - The turn session writes no battle state: the player changes the weather with its own moves over eight turns.
  - Controlled rolls: the doubles target; the species guess for a two-Ability target; `if_random_less_than` never taken (255); ties go to the lowest move slot.

  Every row holds the candidate and Splash. Splash scored 100 on every ROM. The log also records what `get_weather` returned; on the fixed build it matched the current weather, or "none" when clear or suppressed for healing.

  **Differences.** Candidate score; a bold score disagrees with the move. "Chosen" means the AI picked the candidate over Splash.

  | Case (target unless noted) | Stock 1.1 and pre-fix | Fixed (expected and observed) |
  | --- | --- | --- |
  | Clear, Hail vs Ninjask | **92** | 100, chosen |
  | Clear, Hail vs Grimer (Stench) | **101, chosen** | 100 |
  | Clear, Sunny Day vs Ninjask or Grimer | **101, chosen** | 100 |
  | Clear, Rain Dance vs Grimer | **92** | 100, chosen |
  | Clear, Rain Dance vs Ninjask | **101, chosen** | 100 |
  | Clear, Rain Dance, slower Speed Boost *user* vs Snorlax | **101, chosen** | 100 |
  | Clear, Sandstorm vs Kyogre (Drizzle; state only reachable by writing it) | **92** | 100, chosen |
  | Clear, Moonlight vs Ninjask, Grimer or Kyogre; Morning Sun vs Ninjask | **100** | 102, chosen |
  | Same, user at full HP | **95** | 97 |
  | Same, user faster | **90** | 92 |
  | Rain or hail, Moonlight, target Cloud Nine or Air Lock | **100** | 102, chosen |
  | Sand, Moonlight, *user* Cloud Nine | **100** | 102, chosen |
  | Rain, Synthesis, target Air Lock | **100** | 102, chosen |

  **Controls**, identical on all three ROMs:

  | Case | Score |
  | --- | --- |
  | Clear vs Snorlax (no matching Ability) | weather moves 100, healing 102 |
  | Clear, Hail or Rain Dance vs Grimer guessed Sticky Hold | 100 |
  | Weather move already set (including downpour, Drizzle, Drought and Sand Stream values), with or without Cloud Nine or Air Lock | 92 |
  | Hail, Sunny Day or Rain Dance under a different weather; Sandstorm in rain | 101; 100 |
  | Healing in rain, sand or hail; in sun, also with Cloud Nine | 100; 102 |
  | Rain Dance, user faster: Swift Swim, Rain Dish, Speed Boost | 100, 101, 100 |
  | Rain Dance, user slower: Water Veil, Swift Swim | 100, 101 |
  | Clear, Hail, Sunny Day or Rain Dance at 30% HP | 99 |

  **Turns** (AI Jolteon, player Grimer; Moonlight score at clear, rain, sun, four turns of sand, clear again after it expired). Stock and pre-fix: 95, 95, 97, 90, 90, 90, 90, 90. Fixed: **97**, 95, 97, 90, 90, 90, 90, **92**. The sand and final scores are lower because the user had taken sand damage.

  **Doubles** (both AI battlers in every row). Clear Hail scored 92 on stock and pre-fix when the AI's chosen target was a Ninjask and 100 when it was the Snorlax beside it; fixed scored 100 either way. Clear Moonlight vs the Ninjask scored 100, fixed 102. With Cloud Nine on the AI's own partner in rain, both battlers scored 100, fixed 102. Each battler's Rain Dance followed its own Ability on all ROMs.

  **Engine checks**, identical on all three: Moonlight from 66 of 220 HP ended at 176 clear, 121 rain, 212 sun, 108 sand or hail (after 13 weather damage), and 176 in rain with Cloud Nine or hail with Air Lock. Rain Dance and Sunny Day failed on their own weather despite suppression.

  **Evidence** (mGBA 0.11.0): `rtk make earthbrown` passed (15,403,808 bytes linked) and `rtk make compare_firered_rev1` reported `OK`. All 104 rows passed on each of the three ROMs; for stock and pre-fix that means showing the old scores. Other sessions were editing this tree, so the final pair was built from one private copy of it, differing only in this fix (the fixed ROM is byte-identical to the live build). Both include the other unreviewed changes then present. SHA-1: FireRed 1.1 `dd5945db9b930750cb39d00c84da8571feebf417`, pre-fix `1d6a0babf28a3749a93d3891bb846d4838526fb1`, fixed `517fbe0388911b2f73a5ba6a991c46a2b375dea7`. An earlier run against a pre-fix build of the tree before the fix (`5cc2b7f410b10fc905e212545367dc8c043aaf6a`, in `build/weatherai-test/prefix/`) gave the same results.

  ```powershell
  rtk make earthbrown
  rtk make compare_firered_rev1
  rtk proxy python tests/weatherai/run.py
  ```

  The Move-history AI change below later updated the Fly scoring rows. The harness now has 106 rows. The weather-only `matched/fixed` ROM is expected to retain stock Fly scores.

  The harness runs a private copy of mGBA under `build/weatherai-test/`, so concurrent harnesses do not share `qt.ini`.

  Remaining gaps:

  - [x] Semi-invulnerable typing was swapped but unreachable. Fixed with the move-history checks; see **Move-history AI** below.
  - [ ] Not treated as this bug: under Cloud Nine or Air Lock, replacing one weather with another still scores +1. By source inspection, a Rain Dish user still gets +1 for Rain Dance while it is raining (net 93), and no rule considers Sand Veil, or Dig and Dive avoiding weather damage.
  - [ ] Trainer Tower, Battle Tower and e-Reader battles.
  - [ ] Physical hardware, two-console link play and Pal Park.
  - [ ] Other regression suites.

  Independent Codex review ran all 106 rows on the archived weather-only build with stock Fly expectations. All passed. The complete current matrix also passed 106 of 106 each on stock FireRed 1.1, the matched weather pre-fix build, and the build with both fixes. The stock ROM matched `firered_rev1.sha1`.

- [x] **Move-history AI** — Use observed moves and guard the AI's move effect, power and type lookups. **Reviewed 2026-12-27.**

  **Cause.** Without `BUGFIX`, for `AI_TARGET`, `Cmd_if_has_move_with_effect` always jumps and `Cmd_if_doesnt_have_move_with_effect` never does, whatever the player has used. The record they should read also fills with repeats (one entry per decision, eight slots, so an eight-turn run of one move leaves no room for Protect), stores `MOVE_UNAVAILABLE` (0xFFFF, past the end of `gBattleMoves`) and survives switches, so a replacement inherits its predecessor's moves.

  **Fix** (`EARTHBROWN` only).

  - Both commands test the recorded moves and branch on the result.
  - The record holds each move once, skips `MOVE_UNAVAILABLE`, and is cleared when the AI finds another party slot in that battle position. `struct BattleHistory` gains two bytes in what was padding; it stays 0x30 bytes, lives in battle heap memory and is never saved. The AI still does not read the player's unused moves.
  - `AI_CV_Sleep` checks `AI_USER`, not `AI_TARGET`, for Dream Eater and Nightmare: they are the moves that exploit the target's sleep.
  - `AI_CV_SemiInvulnerable`, now reachable, has its hail (Ice) and sandstorm (Rock, Ground, Steel) type checks swapped back, and `get_weather` reports no weather for it under Cloud Nine or Air Lock.
  - `get_move_effect_from_result` treats a result of `MOVES_COUNT` or more as `MOVE_NONE`. The history fix made Fly and Dig reach it with `MOVE_UNAVAILABLE` (`0xFFFF`) as the target's last move. The check is in the command, so its other script callers get it too.
  - `get_move_type_from_result` and `get_move_power_from_result` do the same. The Defense-raising, Sp. Def-raising, Disable, Counter and Mirror Coat rules pass them the target's last move. Stock reads past the table there too and is left as it is.

  **Scripts that use the checks.** `AI_TARGET` forms: Sleep, healing, Rest, Protect, charge-up moves, semi-invulnerable moves and Snatch. The only `AI_USER` use (Toxic) already worked.

  **Differences** (candidate score beside Splash, which stayed at 100). Scores depending on a random branch give the value every `if_random_less_than` saw; otherwise 255, so none was taken.

  | Case | Stock 1.1 and pre-fix | Fixed (expected and observed) |
  | --- | --- | --- |
  | Razor Wind, Skull Bash or Sky Attack; no Protect seen (also: only Endure seen, or Protect known but never used) | 98 | 100 |
  | Razor Wind at 30% HP, nothing seen | 98 | 99 |
  | Fly or Dig, nothing seen; user not outsped | 99; 99 | 100; 101 |
  | Sing with no Dream Eater or Nightmare (also with the *target* known to have one) | 101 | 100 |
  | Recover, no Snatch seen (roll 50) | 100 | 102 |
  | Rest, no Snatch seen (roll 20) | 100 | 103 |
  | Protect, no healing or Defense Curl seen | 100 | 102 |
  | Snatch at a low-HP, faster target, nothing seen (roll 200; 255) | 102; 102 | 98; 101 |

  **Controls**, identical on all three ROMs: charge-up 98, Fly 99, Recover 100 (roll 50) and Rest 100 (roll 20) once Protect, Detect or Snatch is seen; Protect 100 and Snatch 102 once Recover or Defense Curl is seen; Sing 101 when the user knows Dream Eater or Nightmare.

  These change how often the EarthBrown AI picks these moves: Protect, charge-up moves, Fly and Dig more; Snatch and unsupported sleep moves less.

  **Regression.** `tests/movehistoryai/run.py`, using the weather harness and its mGBA script (same new-game setup, AI flags 7, doubles target and tie rolls).

  - Fixture rows write the record, the target's last move, its party index or the user's first-turn flag as `BattleAI_SetupAIData` is entered. The game's recorder and scripts then run. They also cover an older move, repeats, `MOVE_UNAVAILABLE`, a full record and a switch.
  - Doubles rows give each player position its own record; both AI battlers read the one for their target.
  - The turn session writes no battle state. The player uses Splash for eight turns, then Protect, switches, and attacks. Stock and pre-fix scored Razor Wind 98 on all 13 decisions, with their record full of Splash before Protect was used. Fixed scored 100 for nine decisions, 98 for the two after Protect, and 100 again against the new Pokémon.
  - `tests/weatherai/run.py` now covers Fly in clear, hail and sandstorm by type, under Cloud Nine and Air Lock, and in doubles: fixed scores 100 or 101, stock and pre-fix 99.

  **Link play.** As for Weather AI above, no link battle runs these scripts or the recorder. Trainer Tower, Battle Tower and e-Reader battles use the same AI and do change.

  **Evidence before the lookup guard** (mGBA 0.11.0): `rtk make earthbrown` passed (15,403,808 bytes linked, the same as pre-fix) and `rtk make compare_firered_rev1` reported `OK`. `tests/movehistoryai/run.py` passed 57 of 57 rows and `tests/weatherai/run.py` 106 of 106 on each of the three ROMs; for stock and pre-fix that means showing the old scores. The move-history pre-fix ROM was built from a private copy of the tree taken before the edits; the fixed ROM built there is byte-identical to the live build. SHA-1: FireRed 1.1 `dd5945db9b930750cb39d00c84da8571feebf417`, pre-fix `517fbe0388911b2f73a5ba6a991c46a2b375dea7`, fixed `306481c922d97787cd177df7c346ddea3fbcf495`. The weather run used its older pre-fix ROM, `5cc2b7f410b10fc905e212545367dc8c043aaf6a`.

  Independent Codex review reran all 57 move-history rows on each archived ROM. All passed their build-specific expectations. The pre-fix ROM failed 37 rows when judged against the corrected behavior. Both EarthBrown ELFs allocate `0x30` bytes for `BattleHistory`, and the stock ROM matches `firered_rev1.sha1`.

  ```powershell
  rtk make earthbrown
  rtk make compare_firered_rev1
  rtk proxy python tests/movehistoryai/run.py
  rtk proxy python tests/weatherai/run.py
  ```

  **Lookup guard** (mGBA 0.11.0). Six added rows cover Fly and Dig with clear weather, a faster AI user and no Protect or Detect seen. Each asserts the move ID entering the lookup, the effect leaving it and a script advance of one byte. An unguarded out-of-range read lands in map data, so for the duration of that lookup the test writes `0xEE` over the byte it would read. The unpoisoned byte was 153 on both the pre-guard and guarded builds, so the pre-guard build returns a wrong effect without the marker too.

  Results are the same for Fly and Dig: candidate score, then the lookup.

  | Target's last move | Stock 1.1 and history pre-fix | Pre-guard | Guarded |
  | --- | --- | --- | --- |
  | `MOVE_UNAVAILABLE` | 99; not reached | 101; `0xFFFF` gives 238 (the marker), **fails** | 101; `0xFFFF` gives 0 (`EFFECT_HIT`, as for `MOVE_NONE`) |
  | `MOVE_NONE` | 99; not reached | 101; gives 0 | 101; gives 0 |
  | `MOVE_LOCK_ON` | 99; not reached | 100; gives 94 (`EFFECT_LOCK_ON`) | 100; gives 94 |

  | ROM | SHA-1 | Move history | Weather |
  | --- | --- | --- | --- |
  | Stock FireRed 1.1 | `dd5945db9b930750cb39d00c84da8571feebf417` | 63/63 | 106/106 |
  | History pre-fix | `517fbe0388911b2f73a5ba6a991c46a2b375dea7` | 63/63 | not run |
  | Weather pre-fix | `5cc2b7f410b10fc905e212545367dc8c043aaf6a` | not run | 106/106 |
  | Pre-guard, judged as fixed | `306481c922d97787cd177df7c346ddea3fbcf495` | 61/63: `fly-last-unavailable` and `dig-last-unavailable` fail | not run |
  | Guarded | `45c762e3a16a82995242c856733da752ef3bdf59` | 63/63 | 106/106 |

  The failing assertion for Fly is `lookups [(1, 19, 65535, 238, 1)], wanted [(1, 19, 65535, 0, 1)]` (battler, candidate, move in, effect out, script advance). Dig's is the same with candidate 91. `rtk make earthbrown` passed (15,403,808 bytes linked, unchanged) and `rtk make compare_firered_rev1` reported `OK`. The pre-guard and guarded ROM and ELF pairs are under `build/movehistoryai-test/matched/`; between those builds the only source file changed was `src/battle_ai_script_commands.c`.

  The last command below was that guard's pre-guard control, which failed exactly its two rows at the time.

  ```powershell
  rtk proxy python tests/movehistoryai/run.py --fixed build/movehistoryai-test/matched/preguard/pokeearthbrown
  ```

  **Type and power lookup guard** (mGBA 0.11.0). Every one of these rules looks up the power of the target's last move first. The rules with a type lookup reach it only if power is nonzero. Twenty-three added rows cover all five rules. They assert the move ID entering each lookup, the value leaving it and a script advance of one byte, using the same `0xEE` marker for out-of-range reads. In the archived pre-guard ROM, the original bytes at those positions were 6 for power and 153 for type.

  Candidate score after `MOVE_UNAVAILABLE`; Splash is 100. Stock, history pre-fix and pre-guard score alike.

  | Rule (candidate) | Unguarded | Guarded (same as `MOVE_NONE`) |
  | --- | --- | --- |
  | Defense-raising (Harden, half HP, roll 0) | 98 | 100 |
  | Sp. Def-raising (Amnesia, half HP, roll 0) | 100 | 100 |
  | Disable | 101 | 99 |
  | Counter | 99 | 100 |
  | Mirror Coat (roll 0) | 99 | 100 |

  Pound and Surf controls give their own power and type (40 and Normal, 95 and Water) and unchanged scores on every ROM.

  Once power is guarded, the scripts stop before the type lookup for an unavailable move. To test the type check itself, four `-typeswap` rows write `MOVE_UNAVAILABLE` into the target's last move between the two lookups. The game cannot do that.

  | ROM | SHA-1 | Move history | Weather |
  | --- | --- | --- | --- |
  | Stock FireRed 1.1 | `dd5945db9b930750cb39d00c84da8571feebf417` | 86/86 | 106/106 |
  | History pre-fix | `517fbe0388911b2f73a5ba6a991c46a2b375dea7` | 86/86 | not run |
  | Weather pre-fix | `5cc2b7f410b10fc905e212545367dc8c043aaf6a` | not run | 106/106 |
  | Pre-guard (effect check only), judged as fixed | `45c762e3a16a82995242c856733da752ef3bdf59` | 77/86 | not run |
  | All three lookups guarded | `be33036a2b0e48bee5ad00951121c830e8f0ccea` | 86/86 | 106/106 |

  The nine pre-guard failures are the five `-last-unavailable` rows and the `-typeswap` rows for Defense, Sp. Def, Counter and Mirror Coat. `rtk make earthbrown` passed (15,403,808 bytes linked, unchanged) and `rtk make compare_firered_rev1` reported `OK`. The pairs are `preguard-typepower` and `guarded-typepower` under `build/movehistoryai-test/matched/`; between those builds the only source file changed was `src/battle_ai_script_commands.c`.

  ```powershell
  rtk proxy python tests/movehistoryai/run.py --fixed build/movehistoryai-test/matched/preguard-typepower/pokeearthbrown
  ```

  That command is this guard's pre-guard control and is expected to fail those nine rows.

  Independent Codex review verified that all three compiled commands check the full 32-bit result before reading the move table and advance the script once. The guarded ROM (`be33036a…`) passed all 86 move-history cases and all 106 weather cases in fresh mGBA runs with private settings. All six Fly and Dig lookup cases passed. Fresh controls reproduced exactly the two unavailable-move effect failures and the nine power and type failures on their respective pre-guard ROMs. The archived stock and pre-fix matrices also passed their build-specific expectations, and stock matched `firered_rev1.sha1`.

  Remaining gaps:

  - [ ] The record is still partial: a move is seen only when the AI next decides with that position as its target, and a Pokémon that leaves is forgotten once the AI looks at its replacement.
  - [ ] Not treated as this bug: no rule considers that Dig and Dive users take no weather damage.
  - [ ] Trainer Tower, Battle Tower and e-Reader battles.
  - [ ] Physical hardware, two-console link play and Pal Park.
  - [ ] Other regression suites.

- [x] **Celadon meeting location** (Codex reviewed) — The Summary screen named a Celadon City met location "CELADON DEPT." while the player was inside the Department Store. Under `EARTHBROWN`, `GetMapNameGeneric_` (`src/region_map.c`), which only the Summary memo calls, now returns the stored location's own name. Ported from poke-fireleaf-definitive `49076b83f`. Display only: no stored value, save layout, link or Pal Park data changes.

  Evidence (2026-12-30, mGBA 0.11.0, `tests/celadonmetlocation/run.py --prefix <pre-port ROM>`): `make earthbrown` and `make compare_firered_rev1` (`OK`) passed, and all 6 jobs passed. EarthBrown SHA-1 `5212e720e83a760226798e2f1370742cb174ff4d`. Stock FireRed 1.1 and the pre-port EarthBrown showed CELADON DEPT. on the ground floor, fifth floor, roof and elevator, including after Continue; EarthBrown showed CELADON CITY. PALLET TOWN, trade and fateful encounter memos were unaffected. Party count, decoded fields and raw records matched the fixture before and after viewing and after reload. One disposable stock save was used, with the party, met fields, flag and warps set by calling game functions. Hardware, link and Pal Park tests have not been run.

- [x] **Move detail displays** — Show `---` where the move screens printed a number the battle code never uses. **Codex reviewed.** Ported from FireLeaf Definitive (`790164426`, `013da6ed9`).

  **Fix** (`EARTHBROWN` only). Summary, Move Relearner and TM Case. Vital Throw shows no accuracy and Spit Up shows no power. 29 status moves whose battle scripts never roll accuracy also show none (`MoveShowsAccuracy` in `src/pokemon_summary_screen.c`); Skill Swap and Snatch are the two that are TMs. Move data and battle code are unchanged, and no save, Pokémon or link data is involved.

  **Regression** (`tests/movedetails/run.py`, mGBA 0.11.0, new game with no save). Stock FireRed 1.1 and pre-fix EarthBrown each fail the same 64 of 87 rows with the old values (31 Summary, 31 Move Relearner, 2 TM Case); fixed passes all 87. Ordinary numeric and `---` controls match on all three ROMs, and `gBattleMoves` is byte-identical. At accuracy -6 against evasion +6, Vital Throw hit 24/24 and Pound 8/24 on each ROM. Spit Up failed with no Stockpile and dealt 60/120/180 on stock and 74/148/222 on both EarthBrown builds: the wild Blissey rolled Defense 41 and 33 respectively, with Attack 85 in all three. `replay.py` matched all 261 verdicts and rejected 11 broken copies of the fixed log, including short accuracy trials. Four mocked cleanup tests passed with and without an existing qt.ini, covering success, launch failure, kill failure and wait failure. The updated runner has not been tested live. `rtk make earthbrown` passed and `rtk make compare_firered_rev1` reported `OK`.

  | ROM | SHA-1 |
  | --- | --- |
  | Stock FireRed 1.1 | `dd5945db9b930750cb39d00c84da8571feebf417` |
  | Pre-fix EarthBrown (`154300805`) | `fccb9ee0c763a381aa9c3281134ca52633ff9f3c` |
  | Fixed | `5cd24aa457baa5a229fd487d442d89490c426c02` |

  **Limits.** Skill Swap is in no level-up learnset, so the test writes it over one Shuppet learnset entry in the emulator's ROM copy for the Move Relearner row. The Summary's select-a-move-to-forget view shares the changed function but is not driven. Physical hardware is untested.

- [x] **Soft-Boiled egg transparency** (Codex reviewed) — Brick Break, Rage and Whirlpool leave alpha blending on, so Soft-Boiled's semi-transparent egg came out see-through. Ported from FireLeaf Definitive (`b4311b7e`).

  **Fix** (`EARTHBROWN` only). `Move_SOFT_BOILED` in `data/battle_anim_scripts.s` runs `blendoff` before the egg is created. The empty shell's later fade is unchanged. Animation script only: no battle code, move data, save, Pokémon or link data.

  **Regression** (`tests/softboiled/run.py`, mGBA 0.11.0, new game with no save): 30 of 30, ten cases on each ROM. Stock FireRed 1.1 and pre-port EarthBrown drew all 136 egg frames see-through in the seven trigger cases (Brick Break, Rage, Whirlpool, Brick Break a turn earlier, Whirlpool's trap turn, the user's own Brick Break, the foe's Soft-Boiled); fixed EarthBrown drew none. Plain Soft-Boiled, Brick Break with no Soft-Boiled and animations off are the non-trigger controls. Against pre-port, fixed EarthBrown had the same HP, messages, animation length and number of game-logic `Random()` calls, and screenshots differ only around frames where the blend registers differ.

  **Fade.** On every animation in all three ROMs, `BLDCNT` is `0x3F40` and alpha runs 16/0 to 0/16 one level at a time over 47 consecutive frame records. Retail steps one level every third frame, not every frame. A level sometimes shows one record late in the once-per-frame register sample, on stock as well, so each level may start one record either side of that grid. Frame records must be consecutive from the animation's first frame through the fade.

  `replay.py` matched all 30 verdicts on the archived logs, failed all seven pre-port trigger cases when judged as fixed, and failed five altered fixed logs on the expected check: fade records removed, a middle fade record removed, blend registers zeroed, blending left on for the frame before the fade, and one level held two records long.

  `rtk make earthbrown` passed and `rtk make compare_firered_rev1` reported `OK`. Linked ROM size is 15,403,920 bytes before and after; the image is 16,777,216 bytes.

  | ROM | SHA-1 |
  | --- | --- |
  | Stock FireRed 1.1 | `dd5945db9b930750cb39d00c84da8571feebf417` |
  | Pre-port EarthBrown (`fec58387c`) | `650e0b19998aad4cc667a7e69a77b21c272397cc` |
  | Fixed | `a9c43dbe2a14c5b1f235d4c59f12413aa3ec8e28` |

  Still pending:
  - [ ] Two-console cable and Wireless Adapter battles with stock retail partners, including Union Room.
  - [ ] Physical hardware.
  - [ ] Double battles, including Soft-Boiled from a partner position.
  - [ ] Other regression suites.

- [x] **Cancelled Focus Punch and Rage in double battles** (Codex reviewed) — In doubles, pressing B on the right Pokémon to redo the left one's action leaves the cancelled move in `gChosenMoveByBattler`. A switch or item does not overwrite it, so a cancelled Focus Punch still charges and a cancelled Rage stays active. Ported from FireLeaf Definitive (`f8e310834`).

  **Fix** (`EARTHBROWN` only, outside link battles). The `B_ACTION_CANCEL_PARTNER` case of `HandleTurnActionSelectionState` in `src/battle_main.c` sets the left Pokémon's remembered move to `MOVE_NONE`. The right Pokémon's selection is unchanged, and link battles keep the retail behavior. No save state, Pokémon data, move data or packet changes.

  **Regression** (`tests/focuspunch/run.py`, private copy of mGBA 0.11.0, new game with no save): 42 of 42, fourteen scenarios on stock FireRed 1.1, pre-port EarthBrown and fixed EarthBrown, in a local double battle driven by button input. The scenarios and verdict logic are FireLeaf's; the fixture's mailbox is moved.

  - Stock and pre-port: `plain-cancel` keeps Splash recorded, `cancel-switch` and `cancel-item` still charge Focus Punch, `cancel-partner-punch` charges both Pokémon, and `rage-cancel-item` keeps Rage active for a second Attack stage.
  - Fixed: the cancelled move is `MOVE_NONE` and does not charge, only the right Pokémon charges in `cancel-partner-punch`, and Rage clears with only the X Attack's stage.
  - Normal and interrupted Focus Punch, selecting it again, replacing it with another move, a partner switch, a switch, an item and uncancelled Rage behave the same on all three.
  - `link-cancel-switch` sets `BATTLE_TYPE_LINK` only while B is handled, and fixed matches retail. This exercises the guard; it is not a link battle.

  **Test mailbox.** FireLeaf's mailbox at `0x0203FC00` overlaps the last 8 bytes of `__malloc_current_mallinfo` (`0x0203FBE0`-`0x0203FC07`) on both EarthBrown builds, so the first 42/42 run wrote into linked memory during setup. Stock's linked EWRAM ends at `0x0203FBAF` and was clear. The verdicts here are from a rerun after the move; its three logs are byte-identical to the first run's.

  | EWRAM range | Use |
  | --- | --- |
  | up to `0x0203FC07` (stock: `0x0203FBAF`) | linked data |
  | `0x0203FD00`-`0x0203FD43` | stub, 68 bytes |
  | `0x0203FE00`-`0x0203FE1F` | trainer party |
  | `0x0203FF00`-`0x0203FF2F` | mailbox, 48 bytes (new) |

  `tests/focuspunch/stub.s` is the roamer stub with the new mailbox; `tests/roamer/stub.s` is unchanged. `run.py` reads each ELF and stops if linked data, the mailbox, stub or party overlap, and this check rejects the old address on both EarthBrown ELFs. A one-off probe also compared the mailbox, stub and party bytes every frame between test calls: on all three ROMs the mailbox and party were zero after New Game, and nothing changed across 75,947 to 77,081 checks each.

  **Offline replay** (`test_run_status.py`, five tests): the three fresh logs replayed at 42/42. All six altered copies (`done` removed, or `error` logged with `done` kept) exited 1 with the expected run-status line and unchanged scenario verdicts. In two altered copies of the fixed log, `cancel|264|2` changed to `cancel|0|2` or `cancel|264|0` failed only `link-cancel-switch` (41/42), reporting `(0, 2)` or `(264, 0)` where `(264, 2)` was wanted.

  Run from the repository root with the ROM and ELF pairs in place. Use a new `--workdir` to keep these logs.

  ```powershell
  python -B tests/focuspunch/run.py --workdir build/focuspunch-test/recheck-focuspunch --mgba build\focuspunch-test\mailbox-0203ff00\mgba\mGBA.exe --stock-dir build/focuspunch-test/stock11 --fixed-dir build/focuspunch-test/fixed
  python -B tests/focuspunch/test_run_status.py --workdir build/focuspunch-test/recheck-focuspunch -v
  ```

  `rtk proxy make earthbrown` passed and `make compare_firered_rev1` reported `OK`. Linked EarthBrown size is 15,403,920 bytes before and after (`HandleTurnActionSelectionState` grew 44 bytes, absorbed by alignment); the image is 16,777,216 bytes.

  | ROM | Source | SHA-1 | Scenarios |
  | --- | --- | --- | --- |
  | Stock FireRed 1.1 | `578eb6844` plus the fix, which compiles out | `dd5945db9b930750cb39d00c84da8571feebf417` | 14/14 |
  | Pre-port EarthBrown | `578eb6844` | `a9c43dbe2a14c5b1f235d4c59f12413aa3ec8e28` | 14/14 |
  | Fixed | `578eb6844` plus this change, uncommitted | `68628652f720e06d7d72c2eaf83ee84122c849db` | 14/14 |

  Local archives, ignored by Git: ROM, ELF and map files in `build/focuspunch-test/{stock11,prefix,fixed}/`. The rerun's raw logs, screenshots, replay output, probe and `SHA1SUMS` are in `build/focuspunch-test/mailbox-0203ff00/`. The first run's are in `build/focuspunch-test/archive-578eb6844/`.

  Still pending:
  - [ ] Two-console cable and Wireless Adapter battles with stock retail partners, including Union Room.
  - [ ] Physical hardware.
  - [ ] Rerun the fourteen scenarios on a build that includes the Sticky Hold fix, before publication, if it lands.
  - [ ] Other regression suites.

- [x] **Stuck audio** (reviewed) — Thunder or Thunderbolt with battle effects on can leave a looped sound playing until reset, and so can background music that is fading in. Ported from FireLeaf Definitive (`448abe423`).

  **Cause.** `m4aMPlayImmInit` updates tracks without the player lock. A VBlank between its test of a track's start flag and its clearing of the track starts a note that the clear then forgets, so nothing ends it.

  **Fix** (`EARTHBROWN` only). The function in `src/m4a.c` locks the music player while it works, as the other track updates do, and returns if the player is already locked. A VBlank during that window skips this player, and those chained after it, for one frame. The function grew from 72 to 104 bytes. No save state, Pokémon data, battle rule or packet changes. The Help System melody fix is a separate port and is not included.

  **Regression** (`tests/thunderaudio/run.py`, private copy of mGBA 0.11.0 with its own `qt.ini`, new game with no save, base `0f5772939`): 168 of 168 runs met their expectation, 56 cases on each ROM. No run failed, was skipped or missed its requested track clear.

  | ROM | SHA-1 | Judged as | Passed | Stuck sample note | Stuck tone note | Silent |
  | --- | --- | --- | ---: | ---: | ---: | ---: |
  | Stock FireRed 1.1 | `dd5945db9b930750cb39d00c84da8571feebf417` | stuck | 56 | 23 | 3 | 30 |
  | Pre-port EarthBrown | `68628652f720e06d7d72c2eaf83ee84122c849db` | stuck | 56 | 23 | 3 | 30 |
  | Fixed | `bc50f59063030e8a9f75f38b7a53ca23bba16089` | clean | 56 | 0 | 0 | 56 |

  - Stock and pre-port had the same outcome in every case. Sample notes stuck in `thunder-1`, `3`, `5`, `7` and `10`-`13`, `thunderbolt-1`, `3`, `5`, `7`, `9`, `11` and `14`-`17`, `tackle-1`, `fadein-1`, `2` and `5`, and `fadeback-2`. Tone-generator notes stuck in `fadein-3`, `4` and `9`.
  - A pass on a control does not always mean the bug showed. The 30 silent cases are the 6 unheld ones and 24 held ones that unfixed code survives.
  - All 50 held cases on each ROM recorded the lock free on stock and pre-port and taken on fixed. All 17 forced fade-in cases had one matching hold and resume with VBlank advancing. Natural cases recorded none.
  - The six unheld cases had the same track-clear counts, turn lengths and music peaks on pre-port and fixed.

  **Tightened verdicts** (after the runs; applied to the same logs offline). The live runner, replay and negative controls now share these rules:

  - A log needs exactly one `done|1` and no `error` record. Repeats are kept when parsing.
  - A held battle case needs one complete hold, one matching resume and one injected clear of its track clear, on the first use of the move, with the VBlank counter advancing and the lock taken on fixed or free on stock and pre-port. Natural and effects-off cases may record none of the three.
  - A forced case with no hold record is still listed as `UNREACHED`, and now fails the replay.

  Before the change, `done|0`, a repeated `done|1`, a wrong battle lock or clear, a missing or repeated hold or resume and a stopped counter were all accepted, and a replay with one case unreached exited 0.

  **Offline replay** (`replay.py`, no emulator): all 168 archived logs passed, 56 on each ROM including 18 fade-in cases, with none unreached, and were unchanged afterwards. The outcomes are those in the table. 168 unchanged copies passed, and each damaged copy was rejected for the intended reason, with no unexpected verdict:

  | Damaged copies | Stock | Pre-port | Fixed | Total |
  | --- | ---: | ---: | ---: | ---: |
  | Earlier controls: PCM peak and orphans, and every fade-in control | 287 | 287 | 382 | 956 |
  | Added: completion records, on all 56 logs | 224 | 224 | 224 | 672 |
  | Added: held battle logs (33 per ROM, 12 copies each) | 396 | 396 | 396 | 1,188 |
  | Added: unheld battle logs (5 per ROM, 3 copies each) | 15 | 15 | 15 | 45 |

  The held copies cover a wrong lock, a wrong clear with and without the injected record agreeing, a missing or repeated hold, resume or injection, an unchanged VBlank counter and a hold on the second use. The stuck battle logs of both controls (19 each) now get them too; PCM peak and orphan damage still applies only where a log ends silent.

  `make earthbrown` passed, and `make compare_firered_rev1` reported `OK` before and after the change. Linked EarthBrown size is 15,403,920 bytes before and after; the image is 16,777,216 bytes. All three ROMs have game code `BPRE`, maker `01`, version 1 and a valid header checksum, with the same logo bytes. The Game Freak header stays at `0x100`; 17 of its pointers moved with their tables.

  **Test memory.** FireLeaf's mailboxes (`0x0203FBF0`, `0x0203FC00`) overlap `__malloc_current_mallinfo` on EarthBrown. The port uses `0x0203FD00`-`0x0203FF47`, and `run.py` stops if a ROM links anything there. Linked EWRAM ends at `0x0203FBB0` on stock and `0x0203FC08` on both EarthBrown builds. The call stub is shared with `tests/roamer/`, whose mailbox literal moved from `0x0203FC00` to `0x0203FD80` in the EWRAM audit (`b4053ac11`). `run.py` moves either one to `0x0203FF00` and stops unless the stub holds exactly one of them. This was checked offline on stubs built both ways; no live run has used the audited stub.

  **Player, order and checker failures** (later, offline). Three gaps were reproduced on the rules above: all 99 held battle logs still passed with the hold and injection moved to the `BGM` player, all 150 held logs still passed with the resume before the hold, and a control checker that exited `0` or `2` with no output left the replay at exit `0`. Now:

  - A held battle case must be on `SE1` or `SE2`. Fade-in cases stay on `BGM`.
  - The hold must come before the resume in the log.
  - The replay fails, naming the case, if the control checker exits nonzero or does not finish its report.

  The 168 archived logs replayed again at 56/56 on each ROM, including 18 fade-in cases, with none failed or unreached. The 2,861 damaged copies above are byte-identical to the previous replay's and were still rejected. The new controls, counted separately, are 249 more, each rejected for its player or order: 33 `BGM` holds and 50 early resumes per ROM. `test_verdicts.py` passes 12 tests, with mocked silent exits of `0` and `2` and a normal checker run as the passing control. `SHA256SUMS` verified the archive. No ROM was built and mGBA was not launched, so the live runner has not run with these rules. Output is in `earthbrown-thunder-audio-replay-order/`, beside the checkouts.

  **Complete checker reports** (later, offline). A checker that exited `0` with only the `unchanged` row and a success footer still left the replay at exit `0`. The replay now lists the copies a case calls for from its own log and expectation, using the checker's variant selection, and requires exactly one `PASS` for the unchanged copy and one `FAIL` for each damaged copy. A missing, duplicate, unknown or wrong verdict fails the replay, naming the ROM and case. `test_verdicts.py` passes 14 tests. The 168 archived logs replayed at 56/56 on each ROM, including 18 fade-in cases; 168 unchanged copies passed and 3,110 damaged copies were rejected, all byte-identical to the previous replay's. `SHA256SUMS` verified 1,616 archive files. No ROM was built and mGBA was not launched. Output is in `earthbrown-thunder-audio-replay-report/`, beside the checkouts.

  **Single final footer** (later, offline). The replay accepted the checker's success footer anywhere in its report, any number of times. It now requires exactly one `0 unexpected verdict(s); original log unchanged` line, as the final line. A missing, misplaced or duplicate footer fails the replay, naming the ROM and case, even when the checker exits `0` with every verdict. `test_verdicts.py` passes 14 tests; the three new rewrites (footer before the first verdict, between verdicts, and repeated at the end) failed before the change. The 168 archived logs replayed with exit `0` at 56/56 on each ROM, including 18 fade-in cases, with none failed or unreached; 168 unchanged copies passed and 3,110 damaged copies were rejected. The whole output folder is identical to the previous replay's. The six ROM and ELF files used for symbols match the archived ones, `SHA256SUMS` verified 1,616 archive files and `git diff --check` passed. No ROM was built, no stub assembled and mGBA was not launched. Run from the repository root:

  ```powershell
  python -B tests/thunderaudio/test_verdicts.py -v
  python -B tests/thunderaudio/replay.py --workdir ../earthbrown-thunder-audio-evidence/logs --out ../earthbrown-thunder-audio-replay-footer --stuck build/thunderaudio-roms/stock/pokefirered_rev1 build/thunderaudio-roms/prefix/pokeearthbrown --clean build/thunderaudio-roms/fixed/pokeearthbrown
  diff -rq ../earthbrown-thunder-audio-replay-report ../earthbrown-thunder-audio-replay-footer
  (cd ../earthbrown-thunder-audio-evidence && sha256sum -c SHA256SUMS)
  git diff --check
  ```

  These are new EarthBrown results. The replay of FireLeaf's archived logs in the [port plan](earthbrown-thunder-audio-port-plan.md#offline-replay-of-the-fireleaf-archives) is separate and counts toward none of them.

  To repeat, build the ROMs, keep a pre-fix EarthBrown, and put each `.gba` and `.elf` in `build/thunderaudio-roms/{stock,prefix,fixed}/`. Then run from the repository root:

  ```powershell
  python -B tests/thunderaudio/run.py --expect stuck --roms build/thunderaudio-roms/stock/pokefirered_rev1 build/thunderaudio-roms/prefix/pokeearthbrown
  python -B tests/thunderaudio/run.py --expect clean --roms build/thunderaudio-roms/fixed/pokeearthbrown
  python -B tests/thunderaudio/replay.py --out build/thunderaudio-replay --stuck build/thunderaudio-roms/stock/pokefirered_rev1 build/thunderaudio-roms/prefix/pokeearthbrown --clean build/thunderaudio-roms/fixed/pokeearthbrown
  python -B tests/thunderaudio/test_verdicts.py -v
  ```

  `test_verdicts.py` needs no ROM or emulator. Add `--workdir <logs folder>` to the replay to read logs kept elsewhere.

  Local archive, outside Git: `earthbrown-thunder-audio-evidence/`, beside the checkouts, with the ROM and ELF pairs, raw logs, the first replay, the harness as it was run and `SHA256SUMS`. The tightened replay is in `earthbrown-thunder-audio-replay-tightened/`.

  Still pending:
  - [x] A live mGBA run with the current verdict rules: 56 of 56 clean on the EarthBrown ROM that also has the Help System port (job 5, under the Help System melody entry). Stock and pre-port were not rerun live.
  - [ ] Physical hardware.
  - [ ] Two-console cable and Wireless Adapter play with stock retail partners.
  - [ ] Pal Park.
  - [x] Audio check together with the Help System melody port: job 5 and the one-boot run, both under the Help System melody entry. No audio was listened to.
  - [ ] Other regression suites.

- [x] **Help System melody** (reviewed) — Opening Help during the Poké Flute or Jigglypuff melody stops it, and the rest of the event's wait is silent. Ported from FireLeaf Definitive (`fec479b2414ab0fbafbc3241cb03618328631519`), whose regression has no later change on FireLeaf `main` (`e292a9818`).

  **Cause.** Both melodies play on the SE2 sound player while their event counts down a fixed wait. Help stops SE1 and SE2 and freezes the event, and nothing restarts the melody. The menu sound `SE_SELECT` also plays on SE2, so it would replace a paused melody.

  **Fix** (`EARTHBROWN` only, `src/help_system_util.c`, `src/help_system.c`, `include/help_system.h`). `RunHelpSystemCallback` notes whether SE2 is playing `mus_poke_flute` or `mus_jigglypuff` before stopping it, and calls `m4aMPlayContinue` on SE2 when Help closes. While a melody is held, `HelpSystem_PlaySelectSE` starts the menu sound on SE1 with `MPlayStart`; other builds keep `PlaySE(SE_SELECT)`. The one new EWRAM byte, `sMelodyPaused`, is set each time Help opens and never saved. No save layout, Pokémon data, battle rule, link packet or cartridge header field changes, and Help does not open during link play. The changed source lines match FireLeaf's apart from the macro name. `src/m4a.c` is untouched, so the Thunder fix (`2f445a8a5`) is kept: `m4aMPlayImmInit` is 104 bytes before and after.

  **Builds** (base `e643a4a36`, fixed adds the three uncommitted source files). `compare_firered_rev1` reported `OK`. All three have game code `BPRE`, maker `01`, version 1, a valid header checksum, the same logo bytes and a 16,777,216 byte image. The Game Freak header stays at `0x100`; 17 of its pointers differ from stock on both EarthBrown builds.

  | ROM | SHA-1 | ELF SHA-256 | Linked bytes | Linked EWRAM ends before |
  | --- | --- | --- | ---: | --- |
  | Stock FireRed 1.1 | `dd5945db9b930750cb39d00c84da8571feebf417` | `8ce0726659a60567fd1ccbfe37ab99b52329ff98afec89cc7df4efaacab8a9e6` | 15,403,808 | `0x0203FBB0` |
  | Pre-port EarthBrown | `bc50f59063030e8a9f75f38b7a53ca23bba16089` | `0583684924a676fc87a9eb927099186be2780e76831da92f324fcc0e1622954a` | 15,403,920 | `0x0203FC08` |
  | Fixed | `3764b2629f796a3ba44610eabf6362c66290562b` | `ef3c01fe265b47708c33d1c5c32e721766c16fab54367230732009428194d073` | 15,403,920 | `0x0203FC0C` |

  The pre-port ROM has the same SHA-1 as the published fixed Thunder build.

  **Regression** (`tests/helpmelody/run.py`, private copy of mGBA 0.11.0, a new game with no save for every run): 117 of 117 runs met their expectation, 39 scenarios on each ROM, with no unexpected failure. They cover Jigglypuff, the Poké Flute in the field and from the Bag, and the Snorlax wake-up, with Help opened at several points, twice, with menu navigation, for at least 900 frames or as the first-time welcome, plus an unrelated item fanfare and an ordinary script. Stock and pre-port expectations are passes when the fault appears, which it did in 27 runs on each (54 in all). They matched each other in every tabulated reading.

  | Reading | Stock and pre-port | Fixed |
  | --- | --- | --- |
  | Melody clock at the end, Help opened before the melody ended | Stays where Help stopped it | Reaches the no-Help value: 386 Jigglypuff, 341 field and Bag flute, 275 Snorlax (276 in `snorlax-after`) |
  | Clock while Help is open | Unchanged, or `-1` after a menu sound | Unchanged |
  | Help frames in the three `long` runs | 926 | 926 |
  | Menu sound in the `nav` runs, SE1 / SE2 | 0 / 60 frames | 60 / 0 frames |
  | Menu sound in the `intro` runs, SE1 / SE2 | 0 / 10 frames | 10 / 0 frames |
  | Item fanfare interrupted by Help | Cut short | Cut short |
  | Event outcome and end frame | Same as without Help, within 2 frames | Same, within 2 frames |

  Stock expects `-1` in the `nav` and `intro` runs because `SE_SELECT`, `mus_jigglypuff` and `mus_poke_flute` are all assigned to player 2 in `sound/song_table.inc`: retail's `PlaySE(SE_SELECT)` starts over the stopped melody and replaces its song header.

  **Held notes.** A note sounding when Help opens is released and not started again. On fixed, at most 94 melody frames were lost (`flute_field-held`, `snorlax-held`), under the 100 frame limit for each Help entry. In the six `tail` and `held` runs, Help opens during the last note, so nothing more is heard after it closes, although the clock reaches its end.

  **Fixtures.** Setup calls game functions to set two flags, build the party, add the flute to the Bag and warp. It writes the registered item and the lead Pokémon's sleep status directly, and starts the unrelated fanfare with `PlayFanfare`. Help, the flute and the NPCs are driven with button presses. The scratch ranges are `MAILBOX` `0x0203FD80`-`0x0203FDAF` and `STUB` `0x0203FD00`-`0x0203FD43`, checked by `tests/scratch.py` against each ROM's ELF. FireLeaf's mailbox (`0x0203FC00`) overlaps EarthBrown's linked EWRAM.

  **Verdicts.** Beyond FireLeaf's checks, the port fails a log with a repeated or malformed line, requires the run without Help to sound, ties its melody clock to stock's (and Jigglypuff's to FireLeaf's published 386), and requires the menu sound back on SE2 when no melody is playing.

  **Offline replay** (`replay.py`, no emulator): 117 of 117 archived logs passed with 27 reproductions on each control build, all 33 damaged-log controls were rejected for their intended reason (FireLeaf's 14 and 19 added), and the logs were unchanged. The replay also checks log and screenshot hashes against `manifest.json`.

  These results are sound engine state read every frame: whether a channel owned by the player's tracks is on. No audio was recorded or listened to.

  Archives, ignored by Git, in the main checkout under `build/earthbrown-regression-queue/archive/job1/`: `run-002` (pre-port ROM, ELF, map), `run-003` (stock and fixed), `run-004/work` (logs, screenshots, results, manifest). `run-001` is a build that failed before compiling because of a queue `PATH` error. Run from the repository root, holding the execution slot for the live suite:

  ```powershell
  python tests/helpmelody/run.py --workdir <new folder> --roms stock=<folder>/pokefirered_rev1 prefix=<folder>/pokeearthbrown fixed=<folder>/pokeearthbrown
  python -B tests/helpmelody/replay.py --archive <that new folder>
  ```

  **Combined audio check** (run by the verification coordinator as job 5; passed). Its combined EarthBrown ROM and ELF are byte-identical to the fixed pair above, so the 117 runs and 33 controls apply to the same files. On those files:

  - Thunder, Thunderbolt and music fade harness: 56 of 56 live cases clean. Its replay passed 56 of 56 and reported 1,100 damaged copies with 0 unexpected results, and `test_verdicts.py` passed 14 of 14.
  - Help subset: 18 scenarios on stock and fixed, 36 runs, with 10 expected reproductions on stock and 0 unexpected failures.

  Archives, under `build/earthbrown-regression-queue/archive/job5/`: `run-002-thunder` and `run-003-help`. No audio was listened to.

  **Port review and one-boot run** (2027-01-02, worktree `earthbrown-audio-port-review`, branch `review/earthbrown-audio-ports`, base `e643a4a36`).

  - The Help port was not on `origin/main`. The unmerged port from `port/help-system-melody` was reviewed and copied here rather than written again. Its 54 changed source lines match FireLeaf `fec479b24` apart from the macro name, and its source patch has the SHA-256 that job 5 archived (`cd7b9a709543011923badef2ab2eb082d4e47724d16dbab4a4bc574676ed85eb`).
  - `se_select` is assigned to SE2 and the three Help sounds to SE1, all at priority 5. So while a melody is held, `MPlayStart` on SE1 can replace the Help open sound, and `m4aMPlayContinue` finds SE2 untouched. The only exit from Help that restores the game (state 8) is where SE2 resumes. All eight `SE_SELECT` calls go through `HelpSystem_PlaySelectSE`, which other builds expand to `PlaySE(SE_SELECT)`.
  - A build from this worktree reproduced job 1's fixed ROM (SHA-1 `3764b2629f796a3ba44610eabf6362c66290562b`) and ELF byte for byte, and `compare_firered_rev1` reported `OK`.

  Replayed offline from archived logs, no emulator:

  | Evidence | Result |
  | --- | --- |
  | Original Thunder matrix (`2f445a8a5`), 168 logs | 56 of 56 on stock, pre-port and fixed, none unreached; output identical to the archived footer replay |
  | Job 5 Thunder run on the combined ROM, 56 logs | 56 of 56 clean, none unreached |
  | Job 1 Help matrix, 117 logs | Passed, 33 of 33 damaged-log controls caught |
  | `tests/thunderaudio/test_verdicts.py` | 14 of 14 |

  **One boot per ROM** (`tests/audiochain/chain.py`, new). One new game with no reset: the Help welcome, then Jigglypuff, the field Poké Flute, a Thunder battle, Jigglypuff, a Thunderbolt battle, the field Poké Flute, and a final stop of all sound players. Help is opened once, 60 frames into each of the four melodies. Both battles have effects on and hold the first track clear of the first move (Thunder on SE1, Thunderbolt on SE2).

  | ROM | SHA-1 | Melodies after Help | Stuck notes after Thunder, then Thunderbolt | Final PCM peak |
  | --- | --- | --- | --- | ---: |
  | Stock FireRed 1.1 | `dd5945db9b930750cb39d00c84da8571feebf417` | Lost, all four | 1, then 2 | 88 |
  | Before either fix | `68628652f720e06d7d72c2eaf83ee84122c849db` | Lost, all four | 1, then 2 | 88 |
  | Thunder fix only (`origin/main`) | `bc50f59063030e8a9f75f38b7a53ca23bba16089` | Lost, all four | None | 0 |
  | Both fixes | `3764b2629f796a3ba44610eabf6362c66290562b` | All four finished (clock 386 or 341) | None | 0 |

  All four ROMs met their expectation. Each log was rejected when judged as a build that should behave differently, and all 25 damaged copies of each log were rejected. After each battle the player could walk, map music advanced and a new sound effect started and ended; stock passes those checks too, so the stuck-note reading is what separates the builds.

  The first run (`run-002-chain`) failed on the two unfixed ROMs at the last melody. The probe counted the stuck Thunderbolt note as melody, because the channel still pointed at an SE2 track that no longer held it. That note sounded through all 86 Help frames with the melody clock frozen. The probe now counts only channels an SE2 track holds, and all four ROMs were rerun (`run-003-chain`).

  Not exercised in one boot: the Bag flute, the Snorlax wake-up, menu navigation or a second opening during a melody, Help during a battle, other hold points, fade-in and effects off. Jobs 1 and 5 and the Thunder matrix cover all of these except Help during a battle.

  Archives, under `build/earthbrown-regression-queue/archive/audioreview/`: `run-001-build`, `run-002-chain` (failed probe), `run-003-chain`. To repeat, holding the execution slot:

  ```powershell
  python -B tests/audiochain/chain.py --workdir <new folder> --roms stock=<folder>/pokefirered_rev1 prefix=<pre-Thunder folder>/pokeearthbrown thunder=<main folder>/pokeearthbrown combined=pokeearthbrown
  ```

  **Replay hardening** (reviewed, 2027-01-02, offline: no build, no stub assembly, no mGBA, no queue job). Three gaps let a wrong replay pass. Only `chain.py`, its new controls and this entry changed.

  - **Log order.** `setup|started|1` must appear once, as the first record, and `all|done|1` once, as the last. The seven steps between them must each be one block, in the harness's order, so a record moved into a later step fails. Logged errors, unknown record kinds and wrong field counts fail. A sighting of a stuck note during setup now fails too; the archived logs have none.
  - **Sound player.** The Thunder hold and its injected track clear must be on SE1, and Thunderbolt's on SE2. The first-use, track clear, resume order, lock and VBlank checks are unchanged.
  - **Archive identity.** `--rejudge` checks the folder's `manifest.json`, without rewriting it, against the ROM and ELF given for each selected build and against that build's log and 20 screenshots. A missing, changed, unrecorded or unlisted file fails, naming the file or record, and that build is not judged. This also separates stock from pre-port, which behave alike. The manifest's harness source hashes are not checked: they record the code that made the run, and `chain.py` has changed since. `chain_test.lua` has not.

  To replay the archived run and run the controls, from the worktree root, with the binaries the run's `plan.json` names (`--out` must be new or empty):

  ```powershell
  $a = "..\poke-earthbrown-master\build\earthbrown-regression-queue\archive\audioreview"
  ```

  ```powershell
  python -B tests/audiochain/chain.py --workdir $a\run-003-chain\work --rejudge --roms stock=$a\run-001-build\roms\pokefirered_rev1 prefix=build/thunderaudio-roms/prefix/pokeearthbrown thunder=build/thunderaudio-roms/fixed/pokeearthbrown combined=pokeearthbrown
  ```

  ```powershell
  python -B tests/audiochain/test_verdicts.py --workdir $a\run-003-chain\work --out build\audiochain-controls --roms stock=$a\run-001-build\roms\pokefirered_rev1 prefix=build/thunderaudio-roms/prefix/pokeearthbrown thunder=build/thunderaudio-roms/fixed/pokeearthbrown combined=pokeearthbrown
  ```

  `combined=pokeearthbrown` is the worktree's own build output. After a rebuild that changes it, the archive check will refuse it; the byte-identical pair is `$a\run-001-build\roms\pokeearthbrown`.

  | Check | Result |
  | --- | --- |
  | Genuine replay of `run-003-chain` | 4 boots, 0 unexpected results, exit 0. Each build matched its gba, ELF and 21 recorded files. The readings match the table above |
  | Cross-build judgments | As before: stock and pre-port logs pass as each other, every other mismatch is rejected |
  | Existing damaged copies | 100 of 100 rejected (25 per log) |
  | `test_verdicts.py` against the earlier `chain.py` | 75 of 75 controls not as required: 63 exited 0, 12 were rejected for another reason |
  | `test_verdicts.py` against the hardened `chain.py` | 75 of 75 rejected (exit 1) for the intended reason; the unchanged copy passes |
  | The earlier review's 20 accepted logs and its swapped-log folder | All 20 rejected; the swapped-log replay exits 1 |
  | `tests/thunderaudio/test_verdicts.py` | 14 of 14 |
  | Archived evidence and binaries | 7,787 SHA-256 hashes identical before and after |

  The 75 controls are, for each of the four builds: late start, early finish, trailing record, repeated start, unknown record, interleaved step, and the wrong player on each move with the injected record changed too; a missing and a changed ROM and ELF; and a missing or changed log or screenshot, an added screenshot and a screenshot dropped from both the folder and the manifest. Three more cover swapped stock and pre-port logs, swapped ROM arguments and a missing manifest. All run the real `--rejudge` command on scratch copies. The eight log-order, record and player controls also record the damaged log's hash in the scratch manifest, so the verdict rule, not the hash, has to reject it.

  Representative diagnostics:

  ```text
  stock: FAIL: first record is 'jigglypuff1|help|1|86|60|60|60|0|0|released', wanted 'setup|started|1'
  thunder: FAIL: last record is 'final|pcm|0', wanted 'all|done|1'
  stock: FAIL: steps are not contiguous blocks in the declared order: ['jigglypuff1', 'flute1', 'thunder', 'jigglypuff2', 'thunderbolt', 'flute2', 'final', 'thunder'], wanted [...]
  combined: FAIL: thunder: held record is on SE2, wanted SE1; thunder: injected track-clear record is on SE2, wanted SE1
  stock: FAIL: archive: stock/run.log: sha256 f98cff47849e96b2 does not match the manifest's files entry 6ced0a97e4ac974c
  prefix: FAIL: archive: <roms>\pokeearthbrown.elf: file is missing (recorded as roms.prefix.elf_sha256)
  stock: FAIL: archive: manifest has no record of stock/thunder-menu1.png
  ```

  The archive check compares files with the manifest stored beside them. It finds damage, loss and mix-ups, not a manifest rewritten to match altered files. The live path of `chain.py` was not run after this change.

  These results are sound-engine state read from memory. No audio was recorded or listened to. This follow-up's scratch output is in the worktree under `build/audio-chain-hardening-9818c68e/`, ignored by Git.

  **Start and finish markers** (reviewed, 2027-01-02, offline: no build, no stub assembly, no mGBA, no queue job). The validator accepted an extra `thunder|started|1` or `thunder|done|1` while the genuine first and last records were still there. A `started` record is now allowed only in `setup`, and a `done` record only in `all`. The other log-order, sound-player and archive checks are unchanged. Only `chain.py`, `test_verdicts.py` and this entry changed.

  `test_verdicts.py` has two new controls per build, `extra-start` and `extra-finish`. Each adds one marker inside the Thunder block, keeps the genuine boundary markers and updates only the scratch manifest's log hash. That makes 83 controls: the 75 above and these 8.

  Run from the worktree root, with `$a` as above (`--out` must be new or empty):

  ```powershell
  python -B tests/audiochain/chain.py --workdir $a\run-003-chain\work --rejudge --roms stock=$a\run-001-build\roms\pokefirered_rev1 prefix=build/thunderaudio-roms/prefix/pokeearthbrown thunder=build/thunderaudio-roms/fixed/pokeearthbrown combined=pokeearthbrown
  ```

  ```powershell
  python -B tests/audiochain/test_verdicts.py --workdir $a\run-003-chain\work --out build\audio-chain-markers-1798884304\controls-after --roms stock=$a\run-001-build\roms\pokefirered_rev1 prefix=build/thunderaudio-roms/prefix/pokeearthbrown thunder=build/thunderaudio-roms/fixed/pokeearthbrown combined=pokeearthbrown
  ```

  | Check | Result |
  | --- | --- |
  | The 8 new controls against the earlier `chain.py` | All 8 accepted (exit 0); the other 75 controls behaved as required |
  | All controls against the new `chain.py` | 83 of 83 rejected (exit 1) with the intended diagnostic and no traceback; the unchanged copy passes |
  | Genuine replay of `run-003-chain` | 4 boots PASS, 0 unexpected results, exit 0. Each build matched its gba, ELF and 21 recorded files |
  | Against the run's original `step-chain.log` | All 54 verdict, reading, cross-build and damaged-copy lines identical (live-only preflight and replay-only archive lines left out) |
  | Cross-build judgments | 16 as expected: stock and pre-port logs pass as each other, every other mismatch is rejected |
  | Built-in damaged copies | 100 of 100 rejected (25 per log) |
  | SHA-256 of the regression queue archive, the Thunder ROM folders and the combined pair | 79,371 hashes identical before and after |

  Sample diagnostics:

  ```text
  stock: FAIL: misplaced started marker in step thunder: 'thunder|started|1', only step setup may record it
  combined: FAIL: misplaced done marker in step thunder: 'thunder|done|1', only step all may record it
  ```

  The worktree's combined ROM and ELF still hash the same as the archived pair. Output is in `build/audio-chain-markers-1798884304/`, ignored by Git. The live path of `chain.py` was not run.

  Still pending:
  - [x] Codex review.
  - [ ] Physical hardware.
  - [ ] Game Link Cable play with stock retail partners.
  - [ ] Wireless Adapter play with stock retail partners.
  - [ ] Linked play on two consoles.
  - [ ] Pal Park.

## Preserved glitches

- **Nugget Bridge** — Keep the original repeatable Nugget exploit after losing to the Rocket and returning. Exclude the one-time reward fix from EarthBrown.

## Verification for each fix

- [ ] Reproduce the issue or document the source-level condition.
- [ ] Build EarthBrown and check the stock matching target where applicable.
- [ ] Run a focused regression against the stock control and EarthBrown where feasible.
- [ ] Check save, link and Pal Park implications using the [hardware test matrix](earthbrown-compatibility.md#hardware-test-matrix).
- [ ] Record results and remaining hardware checks before marking the fix reviewed.

## Mail and roamer compatibility testing

- [ ] Test the fixes on a physical GBA and the intended cartridge. Check saving, power cycling, and Flash recovery on a disposable save.
- [ ] Test link play with retail partners. Trade valid Mail both ways, then check link battles and the supported Union Room paths from the [hardware test matrix](earthbrown-compatibility.md#hardware-test-matrix).
- [ ] Test Pal Park on a DS or DS Lite. Verify migration and confirm that valid Mail, unrelated Pokémon, and roamer state survive reloading the cartridge after the DS writes the save.
- [x] Test a save with one damaged slot in mGBA on the current Mail build. The older slot loaded and Mail repair preserved valid party Mail, PC Mail, and PC storage.
