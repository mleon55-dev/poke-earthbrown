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

## Pending fixes

- [ ] **Delayed Ability status cure** — Apply status-curing Abilities on entry, including lead and faint replacement. Check switching and Trace.
- [ ] **Multi-strike contact status** — Apply contact Ability effects to the intended battler. Check the final hit of multi-hit moves.
- [ ] **Disobedience side effects** — Clear the move's pending side effect when the Pokémon disobeys.
- [ ] **Lightning Rod vacant slot** — Prevent an empty battler slot from redirecting attacks in doubles.
- [ ] **Stale Special Defense in doubles** — Refresh the correct battler's stat after leveling up.
- [ ] **Icefall Cave cracked ice** — Reproduce interrupted ice movement and verify navigation after encounters.
- [ ] **Four Island Day Care fence** — Reproduce the trapping position and verify exit after egg events and reload.
- [ ] **Fishing-area lookup bounds** — Verify Pokédex locations against encounter data at boundary maps.
- [ ] **Foresight AI** — Verify the AI checks the intended battler's state.
- [ ] **Facade AI** — Verify move scoring uses the correct status.
- [ ] **Weather AI** — Verify scoring uses the current weather and intended battler.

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
