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

## Pending fixes

- [ ] **PC window leak** — Release the PC menu window on dismissal. Repeat opening and closing it and check resource usage.
- [ ] **Party reorder buffer leak** — Free animation buffers after party swaps. Repeat swaps and check heap usage.
- [ ] **Evolution move-learning blackout** — Keep the move-learning prompt visible after evolution. Reproduce the conflicting input sequence.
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
