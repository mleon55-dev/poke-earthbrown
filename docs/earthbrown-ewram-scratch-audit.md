# EarthBrown EWRAM scratch audit

Audit of the fixed EWRAM addresses that the mGBA suites under `tests/` write to,
made on 2026-12-30 at `0f577293958c07b41738c8086ec75bafe142b058` (`origin/main`,
which includes the Focus Punch commit `0f5772939`). Only test code and this
document changed. Hardware and link testing are still pending.

Reviewed 2026-12-30. The shared guard, archived replay and negative controls passed review.

## What was wrong

Current EarthBrown links EWRAM through `0x0203FC07`. The stock FireRed 1.1, 1.0
and LeafGreen 1.1 builds end at `0x0203FBAF`. Three buffers sat inside linked
memory on at least one ROM:

| Buffer | Old range | Suites | Overlapped on |
|---|---|---|---|
| Call mailbox | `0x0203FC00`–`0x0203FC2F` | 31 (27 Lua fixtures that declare it, plus suites that join or reuse them) | Every ROM that links through `0x0203FC07` |
| Scratch word or record | `0x0203FB00` upward | `dojohint`, `eggspeed`, `tradeevo` | EarthBrown **and stock** FireRed/LeafGreen |
| Scratch word | `0x0203FBE0`–`0x0203FBE3` | `eeveeevo` | Current EarthBrown |

All three fall in the C library's allocator bookkeeping (`__malloc_av_` and
`__malloc_current_mallinfo`). In the linked EarthBrown ELF, the only game object
that pulls the C library allocator in is the assert printer (`AGBPrintf` through
`vsprintf`). That suggests the tables are idle in normal play and explains why
moving the buffers changed no verdicts; it was not traced at run time.

The guards in `alteringcave` and `celadonmetlocation` compared symbol *start*
addresses only, so they could not see an object that began below the buffer and
ran into it.

## Relocations

| Buffer | Old | New | Consumers updated |
|---|---|---|---|
| `MAILBOX` | `0x0203FC00` | `0x0203FD80` | 27 Lua fixtures and `tests/roamer/stub.s` |
| `eeveeevo` `SCRATCH` | `0x0203FBE0` | `0x0203FE00` | `eevee_test.lua` |
| `dojohint`, `eggspeed`, `tradeevo` `SCRATCH` | `0x0203FB00` | `0x0203FE00` | Each suite's Lua |

The stub stays at `0x0203FD00`. `focuspunch` keeps its mailbox at `0x0203FF00`.
No other buffer moved. Every range is inside EWRAM, clear of linked sections and
clear of the other buffers in its suite, on every ROM listed below. Separate
emulator processes reuse addresses.

`tests/roamer/stub.s` is assembled by the runners that use it; each preflight
checks that the assembled stub holds the fixture's mailbox address and the ROM's
`gMain`.

## Preflight guard

`tests/scratch.py` provides `preflight(suite, roms, script, stub, sizes, extra)`.
Before mGBA starts, for each ROM it:

- reads every allocated EWRAM section of the matching ELF, `NOLOAD` included;
- checks that the ELF's ROM segments match the `.gba`, apart from the header;
- requires each scratch declaration to be `local` names with one standalone hex
  literal each, and rejects a computed one, including one continued on the next
  line, quoting the declaration;
- requires every numeral with an EWRAM value, in any spelling (`0X`, leading
  zeros, decimal, float), to be in such a declaration and given a size;
- takes no declaration from a quoted or long-bracket string. An EWRAM address in
  a string still counts as a use, unless its whole line only repeats a
  declaration of buffers the runner has sized, which the script must also
  declare for real;
- rejects a range that leaves EWRAM, overlaps a linked section or collides with
  another range of the fixture (adjacent ranges are accepted);
- names the suite, ELF and conflicting range when it fails.

`tests/test_scratch.py` covers a bad range, a valid replacement, adjacency, a
one-byte overlap, collisions, the end of EWRAM, a stale stub, a mismatched ROM
and ELF, undeclared addresses in alternate spellings, computed declarations and
declarations inside strings (18 tests):

```
python -B tests/test_scratch.py
```

Two faults in earlier versions of the parser were fixed after the reruns below.
It accepted the leading literal of a computed declaration:
`local SCRATCH = 0x0203FD80 - 0x180` was checked as `0x0203FD80`, while Lua uses
`0x0203FC00`. It also took declarations from inside strings, so a string could
stand in for a missing declaration or conflict with a real one. The guard does
not follow arithmetic on a declared name later in a script, or code run from a
string; the buffer sizes must cover what they write.

## Offline replay

```
python -B tests/ewram_audit/recheck.py
python -B tests/ewram_audit/recheck_controls.py
```

`recheck.py` holds a written inventory of the archive: 37 logs, their exit
statuses and their suite/ROM checks. A log, check or exit status that is
missing, extra or different is named and the replay exits 1. Each job log must
hold exactly one SHA-1 record for each ROM and ELF the job ran; a second one is
rejected whether it agrees or not. The same file may appear in several logs.

The expected ranges never come from the log under test:

| Part of a range list | Taken from |
|---|---|
| Buffer sizes, and ranges the fixture does not declare (`lighting`'s `CONTROL`, address and size) | The `scratch.preflight()` call in the suite's `tests/<suite>/run.py`, read with Python's `ast` module without running the runner |
| Declared addresses | The suite's Lua fixture, joined as its runner joins it |
| `STUB` size | The job's archived `stub.bin` |
| `MAILBOX` size | `MAILBOX_SIZE` in `tests/scratch.py` |

A runner that does not call the guard exactly once, with constant sizes and
ranges, is reported instead of guessed at. Every logged range list must hold
exactly the expected ranges; a shortened or changed, missing, extra or repeated
one is named with its log, suite and ROM. The guard then checks the fixture,
ROM, ELF and stub again and must print the logged line.

The archive defaults to `build/ewram-audit`. Set `EARTHBROWN_EWRAM_ARCHIVE` to
the directory containing `logs/` and `runs/` to use a separate archive. Set
`EARTHBROWN_EWRAM_ARTIFACTS` to the checkout containing the referenced ROMs
and ELFs when they are stored outside the source checkout. The scripts read
these files without launching mGBA.

The expectations come from the runners and fixtures as they are now, not from
copies saved with the archive. A later change to either makes the replay fail
until the run is repeated, and a matching change to both a runner and a log
would pass.

On 2026-12-30 it confirmed 32 suites, 96 of 96 logged suite/ROM check records
(some jobs log one ROM twice), 60 of 60 ROM and ELF SHA-1 matches and 37 of 37
exit statuses, 7 of them the recorded nonzero ones, with 0 problems. The
inventory's ROMs agree with the job list in `rerun.py`, which lacks only the
superseded `alteringcave` log. No ROM was built, no stub assembled and mGBA was
not run.

`recheck_controls.py` edits in-memory copies of the logs. The unchanged copy
passes. Each of these exits 1 with a named diagnostic: an empty archive, a
missing suite log, a missing ROM check, a missing exit status (of a passing job
and of a known failure), a missing SHA-1 record, a check or a log duplicated in
place of another, an extra log, a known failure recorded as success, a range
shortened (`MARKERS`, 480 bytes to 1), removed (`CONTROL`), added or repeated,
and an identical or conflicting second SHA-1 record. All 17 controls, the
unchanged copy included, behaved as stated. Before this change the replay
accepted the shortened, removed and added ranges and the identical SHA-1 record
with 0 problems.

`tests/eventtickets/event_tickets_test.lua` is stored with CRLF line endings.
Its one changed line now ends in LF so that `git diff --check` passes.

All 32 runners that start an emulator call the guard. `tests/encounteraudit` is a
static check that starts no emulator. The `focuspunch` runner now calls the shared
helper in place of its own check, with the same ranges and the same stub check.

## Suites

ROM labels: **EB** current EarthBrown; **FR** stock FireRed 1.1; **FR10** stock
FireRed 1.0; **LG** stock LeafGreen 1.1; **pre** the suite's older comparison
build. "Old overlap" lists the ROMs on which the former range hit linked memory.
`MB` is `0x0203FD80`–`0x0203FDAF` and `STUB` is `0x0203FD00`–`0x0203FD43`.

| Suite | ROMs checked | Verified ranges | Old overlap | Moved | Rerun |
|---|---|---|---|---|---|
| `abilitycure` | EB, FR, pre | MB, STUB | mailbox: EB | mailbox | **FR 16/16, pre 9/16, EB 14/16**; same as control (see below) |
| `alteringcave` | EB, FR, FR10, pre | MB, STUB, RANGE_ENTRY `FDF0`–`FDF3`, MARKERS `FE00`–`FFDF` | mailbox: EB, pre | mailbox | 26/26 (see ROMs) |
| `celadonmetlocation` | EB, FR, pre | MB, STUB, SCRATCH `FE00`–`FE07` | mailbox: EB, pre | mailbox | 6/6 jobs; same as archive |
| `clock` | EB, FR, pre | MB, STUB | mailbox: EB | mailbox | 31 jobs, 525 checks; same as control except two real-clock jobs |
| `daycarefence` | EB, FR, pre | MB, STUB | mailbox: EB | mailbox | 22/22; same as archive |
| `disobedience` | EB, FR, pre | MB, STUB, SCRATCH `FE00`–`FE0B` | mailbox: EB | mailbox | 31/31 per build; same as control |
| `dojohint` | EB | MB, STUB, SCRATCH `FE00`–`FE03` | mailbox and scratch: EB | both | 12 jobs, 220 checks; same as archive |
| `eeveeevo` | EB, FR, pre | MB, STUB, SCRATCH `FE00`–`FE03` | mailbox and scratch: EB | both | 19 jobs, 586 checks; same as archive |
| `eggspeed` | EB, FR, LG, pre | MB, STUB, SCRATCH `FE00`–`FE03` | mailbox: EB, pre; scratch: all four | both | 13/13 pre, FR, LG; 14/14 EB; pre-fix bonus control 3/13 as expected |
| `encountermerge` | EB, FR | MB, STUB | mailbox: EB | mailbox | FR 412/412, EB 445/445; same as control |
| `eventtickets` | EB, FR, pre | MB, STUB, SCRATCH `FCC0`–`FCC3` | mailbox: EB | mailbox | 31/31; same as archive |
| `evolearn` | EB, FR, pre | MB, STUB | mailbox: EB | mailbox | FR and EB pass; 2 expected pre-fix failures; same as archive |
| `facade` | EB, FR, pre | MB, STUB, PARTY `FE00`–`FE0F` | mailbox: EB | mailbox | 48 cases per build, 0 failures; verdict lines same as archive |
| `fishingarea` | EB, FR, pre | MB, STUB | mailbox: EB | mailbox | **3 EB failures**; FR and pre pass; same as control (see below) |
| `focuspunch` | EB, FR, pre | MB `FF00`–`FF2F`, STUB, PARTY `FE00`–`FE1F` | none | none | 42/42; same as archive; status tests 5/5 |
| `foresight` | EB, FR, pre | MB, STUB, PARTY `FE00`–`FE5F` | mailbox: EB | mailbox | 25/25 per build; same as control |
| `fossilreward` | EB, FR, pre | MB, STUB | mailbox: EB | mailbox | 27 jobs, 885 checks; same as control |
| `icefall` | EB, FR, pre | MB, STUB | mailbox: EB | mailbox | all pass; same as control |
| `lighting` | EB | MB, STUB, CONTROL `FE00`–`FE07` | mailbox: EB | mailbox | 13 jobs, 396 checks; same as archive |
| `lightningrod` | EB, FR, pre | MB, STUB, PARTY `FE00`–`FE5F` | mailbox: EB | mailbox | 34/34 per build; same as control |
| `mail` | EB, FR | MB, STUB | mailbox: EB | mailbox | all pass; same as control |
| `movedetails` | EB, FR, pre | MB, STUB | mailbox: EB, pre | mailbox | pass, old values fail before the fix as expected; same as control |
| `movehistoryai` | EB, FR, pre | MB, STUB, PARTY `FE00`–`FE5F` | mailbox: EB | mailbox | 86/86 per build; same as control |
| `multistrike` | EB, FR, pre | MB, STUB | mailbox: EB | mailbox | FR 14/14, pre 10/14 (expected), EB 14/14; same as control |
| `partyswap` | EB, FR, pre | MB, STUB | mailbox: EB | mailbox | FR and EB pass; expected pre-fix failure; same as archive |
| `pcwindow` | EB, FR | MB, STUB | mailbox: EB | mailbox | pass; same as archive |
| `roamer` | EB, FR | MB, STUB | mailbox: EB | mailbox | all pass; same as control |
| `softboiled` | EB, FR, pre | MB, STUB | mailbox: EB, pre | mailbox | 30/30; same as control |
| `spdef` | EB, FR, pre | MB, STUB, PARTY `FE00`–`FE5F` | mailbox: EB | mailbox | 6/6 per build; same as archive |
| `starterresearch` | EB, FR | MB, STUB, SCRATCH `FCC0`–`FCC1` | mailbox: EB | mailbox | 24 jobs, 601 checks; same as archive |
| `tradeevo` | EB, FR, pre | MB, STUB, SCRATCH `FE00`–`FE63` | mailbox: EB, pre; scratch: all three | both | 53 jobs, 3691 checks; same as archive |
| `weatherai` | EB, FR, pre | MB, STUB, PARTY `FE00`–`FE5F` | mailbox: EB | mailbox | 106/106 per build; same as archive |
| `encounteraudit` | static | no scratch writes, no emulator | none | none | not rerun |

Addresses in the ranges column drop the leading `0x0203`.

Buffer purposes: the mailbox carries call arguments and results; the stub is a
68-byte trampoline; `PARTY` is a patched trainer party; `SCRATCH` holds a
`SetMonData` argument or record; `RANGE_ENTRY` is a synthetic wild slot;
`MARKERS` receives Pokédex area markers; `CONTROL` drives the VBlank stall.

### Writes to named game state

These are deliberate and are not scratch buffers. All suites write game symbols
resolved from the ELF. Further targets:

- `SaveBlock1`: `dojohint`, `eggspeed`, `encountermerge`, `eventtickets`,
  `fossilreward`, `roamer`, `starterresearch`.
- `SaveBlock2`: `clock`, `lighting` (clock record), `eeveeevo`, `softboiled`
  (options). `clock` also passes an RTC buffer in `r0`.
- Heap blocks from the game's own `Alloc`: `abilitycure`, `lighting`, `mail`.
- Trainer or move data in the emulator's copy of the ROM, and `gBattleMons`:
  `facade`, `focuspunch`, `foresight`, `lightningrod`, `movehistoryai`, `spdef`,
  `weatherai`. `movedetails` patches a learnset; `lighting` patches a stall into
  a ROM copy.
- `softboiled` also writes sprites. `tradeevo` writes party records, Day Care, PC
  storage and the map grid.

## ROMs

| Label | Image | ELF SHA-1 (start) | ROM SHA-1 |
|---|---|---|---|
| EB | `pokeearthbrown.gba` (built here) | `1f19fda0bd70` | `68628652f720e06d7d72c2eaf83ee84122c849db` |
| FR | `pokefirered_rev1.gba` (built here) | `e734516ccdd3` | `dd5945db9b930750cb39d00c84da8571feebf417` |
| FR10 | `pokefirered.gba` (copied, verified) | `8efe327ea23e` | `41cb23d8…` |
| LG | `pokeleafgreen_rev1.gba` (copied, verified) | `801ae855b240` | `7862c67b…` |

The "pre" images are copies of earlier verified builds, staged under the audit
worktree's `build/`, except `alteringcave`'s, which was built here from
`4e27eccfa` (ELF `fb78505cb5df`, ROM `a6da4bc38ab842d3ca9f7c88120e4c2fa1d9fd2b`).
Its runner now expects the build from before the retail-level change. The image
staged first was older, so two of its pre-change jobs failed; that log is kept as
`alteringcave-wrong-prechange.log`. Each job log records the SHA-1 of every `.gba` and `.elf`
it used.

## Reruns

Every suite in the table that starts an emulator was rerun, on all the ROMs it
normally covers, from a fresh work directory with a private mGBA. Fresh logs were
compared with the archived ones. Where they differed, or a current-EarthBrown
result was worse than archived, the same run was repeated with the unmodified
`HEAD` scripts on the same ROMs (the "control"). The archives were made with
older EarthBrown ROMs, and some with older versions of the test scripts.

- **Same as archive:** the logs both runs have are identical.
- **Same as control:** every log is identical with and without the move, so the
  difference from the archive does not come from the move.

No suite was blocked. Non-zero exits that are expected, because a comparison
build from before a fix is meant to fail: the `eggspeed` pre-fix bonus control,
`evolearn`, `partyswap` and `multistrike`.

`clock`'s `r-set` and `r-resume` jobs use the real clock and record wall time, so
they differ on every run.

### Current-EarthBrown failures that predate this change

Both happen with the unmodified scripts. Neither was fixed here: gameplay code and
verdict expectations were out of scope.

- **`fishingarea`** (3 cases: locked `SHELLDER`, Sevii `SHELLDER`, Sevii
  `QWILFISH`). Current EarthBrown lists fewer fishing areas than the test
  expects. `ab31676a4`, which added Surf and fishing encounters to the wild
  tables, is later than the test's last commit (`926e9daff`). The expectations
  look stale; that was not confirmed species by species.
- **`abilitycure`** (`control-faint` and `link-trace-switch`). The archived run
  passed 16/16 on an older ROM. Messages, turn order and the battle's own
  `Random()` calls match stock. The RNG state at the last action menu differs,
  and the run-away message that follows lands one frame later than on stock,
  which points to timing rather than battle logic. Which change added the frame
  was not investigated. `link-trace-switch` is a link scenario, and `AGENTS.md`
  requires link RNG consumption to match retail, so this is worth a follow-up
  before link hardware testing.

## Evidence

Everything below is in the audit worktree and ignored by Git, so it is lost if
the worktree is removed:

- `build/ewram-audit/logs/`: one log per job (command, ROM and ELF SHA-1,
  output, exit code, duration) and one status table per batch.
- `build/ewram-audit/runs/`: fresh work directory per job, with a private mGBA.
- `build/ewram-audit/rerun.py`, `compare.py`, `ranges.py`, `ranges.md`: the job
  list, the log comparison, and the before/after range check per suite and ROM.
- `tests/ewram_audit/recheck.py`, `recheck_controls.py`: the offline replay and
  its controls.
- `build/ewram-audit/control.py`, `cmpctl.py`, `control/`, `head/`: the control
  runs, their comparison and the clean `HEAD` tree they ran from.
- `build/ewram-audit/src-4e27eccfa/`, `build-logs/`: the rebuilt `alteringcave`
  comparison tree and the build logs.
- `build/ewram-audit/originals.manifest`: size and time of every file in the
  earlier worktrees' `build/` folders (with SHA-1 for logs, ROMs and ELFs),
  recorded before the reruns. It matched in full after them. A later comparison of
  size and time on 2026-12-30, after the parser change, found two files changed
  and one gone, all in the main checkout: two Git object files under
  `build/earthbrown-publish-cave/.git/objects/` (`c4/e0c4d0…` and
  `pack/pack-299ecd97….pack`, same sizes, different content) and
  `build/review_fireleaf_audio_archive.py`. The audit's commands do not write
  there; what changed them is unknown. They were left as found.

To repeat a batch from the audit worktree (`a`–`d`):

```
python -B -u build/ewram-audit/rerun.py a
```
