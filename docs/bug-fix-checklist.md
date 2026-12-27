# EarthBrown bug-fix checklist

Track fixes individually against English GBA FireRed 1.1. The EarthBrown target uses `EARTHBROWN` to select its changes. Preserve the matching stock builds and consult the [compatibility guide](earthbrown-compatibility.md) before changing save data or battle behavior.

## Reviewed fixes

- [x] **Roaming Roar** — Prevent Roar from deactivating a fleeing roamer. The mGBA harness covers Roar, player escape, roamer escape, capture and defeat across save and reload.
- [x] **Roaming IV truncation** — Restore all six saved IVs when constructing the encounter. The mGBA harness checks the encounter, re-encounter and caught Pokémon against a known spread and stock FireRed.

## Pending fixes

- [ ] **Roamer status width** — Pass a full-width status value to `SetMonData` when restoring a roamer. Verify status and contest fields survive repeated encounters.
- [ ] **Mail corruption** — Keep held Mail and its records consistent during battle and storage. Validate records and test safe handling of invalid state.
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
- [ ] **Nugget Bridge reward** — Ensure the one-time reward flag remains correct after a loss and rematch.

## Verification for each fix

- [ ] Reproduce the issue or document the source-level condition.
- [ ] Build EarthBrown and check the stock matching target where applicable.
- [ ] Run a focused regression against the stock control and EarthBrown where feasible.
- [ ] Check save, link and Pal Park implications using the [hardware test matrix](earthbrown-compatibility.md#hardware-test-matrix).
- [ ] Record results and remaining hardware checks before marking the fix reviewed.

The reviewed roamer fixes have emulator coverage. Real-cartridge, link and Pal Park verification remains pending.
