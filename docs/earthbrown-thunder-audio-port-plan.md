# Thunder and Thunderbolt stuck audio: port plan

Status: written before the port, when no code was changed, no ROM built and mGBA not launched. The port was later applied and tested on `0f5772939`. For results and current commands see the **Stuck audio** item in the [bug-fix checklist](bug-fix-checklist.md#reviewed-fixes). The sections below are the plan as written.

## Reference commits

| Repository | Commit | Role |
| --- | --- | --- |
| EarthBrown `origin/main` | `fec58387ced7078e6fc2bfd09cb76b556598a090` | Base of branch `review/earthbrown-thunder-audio` |
| FireLeaf Definitive | `448abe42397c314c77a28eb197340483aa1c7f9b` | Fix and regression |
| FireLeaf Definitive | `fec479b2414ab0fbafbc3241cb03618328631519` | Help System melody fix, read for shared code |

The fade-in tightening has no commit of its own. On GitHub, `448abe423` is the only commit that touches `tests/thunderaudio`. The earlier scripts survive only in the FireLeaf archive, `build/thunderaudio-strict/before/`.

`poke-fireleaf-definitive-main` has no Git data and no `tests/thunderaudio`. The history and archives were read from `poke-fireleaf-thunder-audio`.

## Cause

`m4aMPlayImmInit` ([m4a.c:232](../src/m4a.c)) updates tracks without the player lock that the other track routines take.

1. `playsewithpan` reaches `PlaySE12WithPanning` ([sound.c:583](../src/sound.c)). `m4aSongNumStart` starts the song, which sets `MPT_FLG_START` on its tracks.
2. `m4aMPlayImmInit` runs on SE1 and SE2 so that panning applies at once. It tests the start flag, then calls `Clear64byte(track)`.
3. If VBlank lands between the two, `MPlayMain` ([m4a_1.s:1129](../src/m4a_1.s)) sees the same flag, initializes the track, starts a note and links its channel into `track->chan`.
4. The interrupted code then clears the first 64 bytes of the track, including that channel pointer (offset `0x20`).
5. No track owns the channel, so nothing can send it a note-off. With a looped sample it sounds until reset. `m4aMPlayAllStop` does not reach it.

Thunder plays `SE_M_THUNDER_WAVE` and `SE_M_TRI_ATTACK2`. Thunderbolt plays `SE_M_THUNDERBOLT`, `SE_M_HYPER_BEAM` and `SE_M_THUNDERBOLT2`. In the archived stuck cases these sounds leave the looped sample `wave_58` playing; the foe's Splash that follows can leave `wave_57`. The bug is not specific to electric moves: Tackle held at its first clear also sticks.

**Background-music fade-in.** `MapMusicMain` state 7 ([sound.c:103](../src/sound.c)) calls `FadeInNewBGM` ([sound.c:275](../src/sound.c)): start the song, `m4aMPlayImmInit(&gMPlayInfo_BGM)`, set volume 0, stop, fade in. The same window orphans a music note, which the later volume change and stop cannot reach.

**Where the fix acts.** `m4aMPlayImmInit` returns unless `ident == ID_NUMBER`, increments `ident` while it works, then restores it. `MPlayMain` returns at once for a locked player, so it cannot start a note on a track that is about to be cleared.

Side effect: a locked `MPlayMain` also skips the players chained after it for that frame (order: cries, SE3, SE2, SE1, BGM). The other locked routines already do this.

## Proposed source change

Only [src/m4a.c](../src/m4a.c). It is identical to FireLeaf's pre-fix file (ignoring line endings), as are `m4a_1.s`, `m4a_tables.c`, `sound.c` and `m4a_internal.h`. `git apply --check` of the patch below passes.

```diff
@@ void m4aMPlayImmInit(struct MusicPlayerInfo *mplayInfo)
     s32 trackCount = mplayInfo->trackCount;
     struct MusicPlayerTrack *track = mplayInfo->tracks;

+#ifdef EARTHBROWN
+    // Lock the player, as the other track updates do. Otherwise the sound
+    // interrupt can start a note on a track that is about to be cleared, and
+    // nothing ever ends that note (stuck Thunder and Thunderbolt audio).
+    if (mplayInfo->ident != ID_NUMBER)
+        return;
+    mplayInfo->ident++;
+#endif
+
     while (trackCount > 0)
@@
         track++;
     }
+
+#ifdef EARTHBROWN
+    mplayInfo->ident = ID_NUMBER;
+#endif
 }
```

- The guard is `EARTHBROWN` in place of `FIRELEAF_DEFINITIVE`. It keeps the stock targets matching.
- `m4a.o` builds with `old_agbcc` ([Makefile:286](../Makefile)). The new statements follow the declarations, so C89 rules hold.
- The callers are the three `PlaySE*WithPanning` functions and `FadeInNewBGM`.

**Compatibility.** No header, save, Pokémon record, packet, battle calculation or RNG code changes, so there is no save impact and nothing for Pal Park. ROM code grows slightly (not measured). Link play and hardware are untested.

**When implementing**, record the fix and its "no save impact" in the bug-fix checklist and compatibility notes. The main checkout has an uncommitted "Stuck audio" checklist item that is not on `origin/main`.

## Help System melody port: shared code to revisit

FireLeaf `fec479b24` changes `help_system.c`, `help_system_util.c` and `help_system.h`. EarthBrown's copies match FireLeaf's versions from before that commit, and it does not touch `m4a.c` or `sound.c`, so the two ports do not conflict.

- It calls `MPlayStart` on SE1 and `m4aMPlayContinue` on SE2. Both already take the lock and neither calls `m4aMPlayImmInit`.
- Its `FIRELEAF_DEFINITIVE` guards, including the `#else` macro in the header, need the `EARTHBROWN` equivalent.
- Rerun a short Thunder set afterwards, since both fixes touch sound effect playback.

## Regression port

Copy `tests/thunderaudio/` (`run.py`, `thunderaudio_test.lua`, `check_verdicts.py`, `spin.s`) from `448abe423`.

### Required changes

1. **Move the scratch mailboxes.** The script treats the top of EWRAM as unused. In the existing `pokeearthbrown.elf`, `__malloc_current_mallinfo` spans `0x0203FBE0`-`0x0203FC08`, which overlaps both `SPIN_MAILBOX` (`0x0203FBF0`) and `MAILBOX` (`0x0203FC00`). The FireLeaf builds end it at `0x0203FBB0`. Only libc stdio internals appear to lead to `malloc`, so it is probably never written, but that is not proven at run time.
   - Use `MAILBOX = 0x0203FF00` and `SPIN_MAILBOX = 0x0203FF40` in the Lua script, and the latter in `spin.s`.
   - In `run.py`, patch the stub's `0x0203FC00` literal as it already patches `gMain`, so `tests/roamer/stub.s` stays unchanged.
   - Fail the run if `nm -S` shows a linked symbol ending above `0x0203FD00`.
2. **ROM names.** Update the docstring to `make earthbrown`, `pokeearthbrown` and `build/thunderaudio-test/prefix/pokeearthbrown`. The runner takes ROM names from the command line, so no logic depends on them.
3. **Run the full list by default.** FireLeaf's default `CASES` has 13 battle cases and **no fade cases**. Make the default all 56:
   - `thunder-natural`, `thunderbolt-natural`, `tackle-natural`, `thunder-off`, `thunderbolt-off`
   - `thunder-1`..`13`, `thunderbolt-1`..`17`, `tackle-1`..`3`
   - `fadein-natural`, `fadein-1`..`9`, `fadeback-1`..`8`

### No change expected, confirm in the run

- **Symbols.** All of the runner's symbols resolve in the existing `pokeearthbrown.elf`, and `gMain` is `0x030030F0`, the same as the stub constant. That ELF predates the base commit, so recheck on the new builds.
- **Shared helpers.** EarthBrown's `tests/roamer/run.py` differs from FireLeaf's only in ROM names.
- **Fixture.** Lavender Town, Route 8, map groups, the song table and the player battle controller match FireLeaf. A New Game does not force clock setup.
- **Timing.** EarthBrown's main loop also updates the clock and lighting. A natural case that comes out stuck is a finding to investigate, not a reason to relax the verdict.
- **Verdict tables.** Keep `CLEAN_WHEN_HELD`, `PSG_WHEN_HELD`, `CROSSINGS` and the clear counts as starting expectations. Explain any mismatch before editing them.

### Keep as they are

- Forced fade-in: exact lock value (`ID_NUMBER+1` fixed, `ID_NUMBER` pre-fix), the case's own track-clear number, one matching hold/resume pair with VBlank advancing, and a four-bit tone-generator mask.
- Natural fade-in: no hold, resume or injected clear.
- `--expect` sets the required lock value even when a pre-fix case finishes cleanly.
- `check_verdicts.py` controls for wrong lock, wrong clear number (also when the related records agree), and missing or malformed mask.

### Optional tightening

- Require the mask in battle logs too (`need_mask=True`); EarthBrown has no older logs to accept. Add the matching damaged copies.
- Check the lock value on battle holds. In the archive all 66 fixed holds read locked and all 66 pre-fix holds read free. Battle verdicts already reject every pre-fix held log judged as fixed, so this only adds direct evidence.
- Add `replay.py` to rejudge a whole work folder and run the controls on every passing log.

## Offline replay of the FireLeaf archives

Current FireLeaf `run.py --rejudge` and `check_verdicts.py`, no emulator, against all seven archive folders. SHA-256 of the 1164 log, report and script files matched before and after.

**531 logs judged: 447 passed, 84 failed.**

| Failures | Logs | Reason |
| ---: | --- | --- |
| 73 | `thunderaudio-strict/fade` (72) and `strict/run` (1) | Recorded before the tone-generator mask existed; the tightened verdict rejects them |
| 11 | `thunderaudio-test`, `thunder-14`..`24` on `pokefirered_rev1` | A sweep past Thunder's 13 track clears: "never reached that track clear" |

All 224 logs in `thunderaudio-strict/final` passed. In it:

| Forced holds | Lock | Result |
| --- | --- | --- |
| Pre-fix battle (66) | free | 38 stuck PCM, 28 silent |
| Fixed battle (66) | taken | all silent |
| Pre-fix fade (34) | free | 8 stuck PCM, 6 stuck tone generator, 20 silent |
| Fixed fade (34) | taken | all silent |

Judged with `--expect clean`, the pre-fix FireRed final logs pass only the unforced cases (6); all 50 held cases fail.

**Negative controls:** 327 unchanged copies passed and 2079 damaged copies were each rejected for the intended reason; 0 unexpected verdicts.

| Logs | Damage per log |
| --- | --- |
| 249 battle | PCM peak removed, nonzero or empty; orphan looped or not |
| 74 forced fade | wrong lock; wrong clear (two forms); hold removed; resume removed or doubled; counter stopped; mask missing, empty, text or too big |
| 4 natural fade | hold added; four mask forms |

120 passing battle logs with a stuck final note were skipped: `check_verdicts.py` can only damage a clean battle log. The tone-generator controls run on fade logs only.

## Later build and emulator run

Nothing in this section has been run.

1. In this worktree, copy `tools/agbcc` from the main checkout. Set up the MSYS2 environment for `make`.
2. `make compare_firered_rev1` for the stock FireRed 1.1 control.
3. Before patching, `make earthbrown`, then copy `pokeearthbrown.gba` and `.elf` to `build/thunderaudio-test/prefix/`. That is the frozen pre-port ROM with matching symbols.
4. Apply the patch, `make earthbrown`, and rerun `make compare_firered_rev1`. Check the ROM size and that the EarthBrown header is unchanged.
5. Run (56 cases for each of three ROMs, 168 runs):

```powershell
python tests\thunderaudio\run.py --expect stuck --roms pokefirered_rev1 build/thunderaudio-test/prefix/pokeearthbrown
```

```powershell
python tests\thunderaudio\run.py --expect clean --roms pokeearthbrown
```

6. Run the negative controls on the passing logs, then rejudge offline.

**`qt.ini` isolation.** The runner copies `C:\mGBA-0.11.0` (it has `portable.ini`) into `<workdir>\mgba` and writes `qt.ini` only in the copy. The default work folder is inside this worktree. Give any concurrent invocation its own `--workdir`.

**Still unverified after that run:** real hardware, link play and Pal Park.
