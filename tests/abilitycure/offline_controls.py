#!/usr/bin/env python3
"""Controls for the Ability Cure log checks. No mGBA, save file or hardware.

Each control alters a copy of an EarthBrown log from one of the two scenarios
where EarthBrown drops a frame, and requires run.py to give a stated verdict.
They cover the RNG and link-guard comparisons, the VBlank call and battle
callback counts and order, logs that start or end partway through a VBlankIntr,
and the completion records.

    python -B tests/abilitycure/offline_controls.py
        uses small built-in logs, with no ROM or toolchain;
    python -B tests/abilitycure/offline_controls.py --run build/abilitycure-test
        uses the logs a run.py run recorded there, and only reads them. The ROM
        and ELF pairs in the repository must be the ones that made the run.
"""
import argparse
import importlib.util
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
_spec = importlib.util.spec_from_file_location("abilitycure_run", HERE / "run.py")
test = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(test)

SCENARIOS = ("control-faint", "link-trace-switch")
STOCK = "pokefirered_rev1"
MULTIPLIER, INCREMENT = 0x41C64E6D, 0x6073  # Random()

# For the built-in logs. An address only has to fall inside the named function.
FUNCTIONS = [(0x08000000, "VBlankIntr"), (0x08000100, "VBlankCB_Battle"), (0x08000200, "BattleCode")]
INTR_CALL, BATTLE_CALL, LOGIC_CALL = "vblank|08000064", "vblank|08000104", "rand|08000204"
HELPER_SITES = {0x08000240: "lead", 0x08000250: "switch-in", 0x08000260: "trace"}


def advance(value, steps):
    """The RNG state this many Random() calls later, or earlier if negative."""
    for _ in range(abs(steps)):
        if steps > 0:
            value = (value * MULTIPLIER + INCREMENT) & 0xFFFFFFFF
        else:
            value = (value - INCREMENT) * pow(MULTIPLIER, -1, 1 << 32) & 0xFFFFFFFF
    return value


def builtin(scenario, dropped_frames):
    """A short battle that passes: a faint or switch, then one turn and a run."""
    _, species, (status, ability, item), _ = test.CASES[scenario]
    lines, vblanks, logic = ["started|1"], 0, 0

    def vblank(frames, battle=True):
        nonlocal vblanks
        for _ in range(frames):
            lines.append("enter|VBlankIntr")
            if battle:
                lines.extend(["enter|VBlankCB_Battle", BATTLE_CALL])
                vblanks += 1
            lines.append(INTR_CALL)
            vblanks += 1

    def rand():
        nonlocal logic
        lines.append(LOGIC_CALL)
        logic += 1

    def sample(kind, lead, *mover):
        foe = (test.PERSIAN, 0, test.LIMBER, 0)
        rng = advance(test.BATTLE_SEED, vblanks + logic)
        lines.append("|".join(map(str, [kind, *mover, 0, *lead, 1, *foe, vblanks, f"{rng:08x}"])))

    old, new = (19, 0, test.RUN_AWAY, 0), (species, status, ability, item)  # 19 is Rattata
    vblank(3)
    rand()
    sample("menu", old)
    rand()
    sample("move", old, 1)
    vblank(3, battle=False)  # the party menu has its own VBlank callback
    if scenario in test.LINK_SITES:
        for address, name in HELPER_SITES.items():
            if name in test.LINK_SITES[scenario]:
                lines.append(f"cursor|{address:08x}|1|08100000|{test.MARKER:08x}")
    if "trace" in scenario:
        lines.append("msg|100|PORYGON TRACED the foe's LIMBER!")
    vblank(2 + dropped_frames)
    sample("menu", new)
    rand()
    sample("move", new, 1)
    vblank(3)
    rand()
    sample("menu", new)
    vblank(1)
    lines.extend([f"end|{test.RAN}|0|0", "done|1"])
    return lines


def shift(lines, start, counted=0, advances=0):
    """Samples from line `start` on count more VBlank calls and see the RNG further on."""
    changed = lines[:start]
    for line in lines[start:]:
        fields = line.split("|")
        if fields[0] in ("move", "menu"):
            fields[-2] = str(int(fields[-2]) + counted)
            fields[-1] = f"{advance(int(fields[-1], 16), advances):08x}"
        changed.append("|".join(fields))
    return changed


def insert(lines, at, new, counted, advances):
    return shift(lines[:at] + new + lines[at:], at + len(new), counted, advances)


def controls(scenario, lines, functions):
    """(name, altered log, text every problem must hold) for each control.

    A passing control has no problems. Otherwise each listed text must be found,
    and no problem may be anything else.
    """
    handler_call = {test.caller(functions, int(line.split("|")[1], 16)): line
                    for line in lines if line.startswith("vblank|")}
    missing = set(test.VBLANK_CALLS) - set(handler_call)
    if missing:
        sys.exit(f"{scenario}: the log records no call from {sorted(missing)}; was it made by this run.py?")
    menu = max(i for i, line in enumerate(lines) if line.startswith("menu|"))  # the last one
    between = max(i for i in range(menu) if lines[i] == "enter|VBlankIntr")
    frame = ["enter|VBlankIntr", "enter|VBlankCB_Battle",
             handler_call["VBlankCB_Battle"], handler_call["VBlankIntr"]]

    yield "unaltered", lines, []
    yield "one more whole VBlank", insert(lines, between, frame, 2, 2), []
    yield ("one more VBlank without the battle callback",
           insert(lines, between, [frame[0], frame[3]], 1, 1), [])

    intr_entry, battle_entry, battle_call, intr_call = frame
    again = [battle_entry, battle_call]
    twice = "ran VBlankCB_Battle more than once"
    call = max(i for i in range(lines.index(battle_entry), menu) if lines[i] == battle_call)
    yield "second battle callback in one VBlankIntr", insert(lines, call + 1, again, 1, 1), [twice]

    # A log that starts partway through a VBlankIntr has no entry for it.
    first = lines.index(intr_entry)
    for name, prefix, wanted in (
            ("log starts inside a VBlankIntr", [*again, intr_call], []),
            ("log starts inside a battle callback", [battle_call, intr_call], []),
            ("two battle callbacks as the log starts", [*again, *again, intr_call], [twice]),
            ("second callback after a partly logged one", [battle_call, *again, intr_call], [twice])):
        added = sum(line.startswith("vblank|") for line in prefix)
        yield name, insert(lines, first, prefix, added, added), wanted
    # With neither handler's entry logged, the callback's call still comes first.
    if any(line.startswith("vblank|") for line in lines[:first]):
        sys.exit(f"{scenario}: the log already holds VBlank calls before its first VBlankIntr entry")
    reversed_calls = "recorded a VBlankCB_Battle Random() call after its own Random() call"
    for name, prefix, wanted in (
            ("partial interrupt, parent call before callback call", [intr_call, battle_call], [reversed_calls]),
            ("partial interrupt, callback call before parent call", [battle_call, intr_call], []),
            ("partial interrupt, parent call only", [intr_call], [])):
        yield name, insert(lines, first, prefix, len(prefix), len(prefix)), wanted
    # One that stops partway has an entry, with calls still to come. A recorded
    # log goes on past done|1 until mGBA is stopped, so cut after a whole VBlank.
    stopped = lines[:max(i for i, line in enumerate(lines) if line in (intr_call, "done|1")) + 1]
    yield "log ends inside a VBlankIntr", stopped + [intr_entry, battle_entry], []
    yield "two battle callbacks as the log ends", stopped + [intr_entry, *again, battle_entry], [twice]

    # Only the last callback's call goes. Its entry, the call VBlankIntr makes
    # after the callback returns, and done|1 all stay.
    last = max(i for i, line in enumerate(lines) if line == battle_call)
    if intr_call not in lines[last + 1:]:
        sys.exit(f"{scenario}: no VBlankIntr call follows the last battle callback call")
    yield ("missing call in the final battle callback", lines[:last] + lines[last + 1:],
           ["VBlank call count: VBlankCB_Battle run "])

    # VBlankIntr's own call moved ahead of the final callback it encloses, which
    # cannot happen. Without the callback's call too, it must not pass as a log
    # that stops inside that callback.
    entry = max(i for i, line in enumerate(lines) if line == battle_entry)
    call = lines.index(battle_call, entry)
    parent = lines.index(intr_call, call)
    if intr_entry in lines[entry:parent]:
        sys.exit(f"{scenario}: the final battle callback is not inside one VBlankIntr")
    early = ["ran VBlankCB_Battle after its own Random() call"]
    for name, kept in (("", lines[entry:parent]),
                       (", callback's call removed", lines[entry:call] + lines[call + 1:parent])):
        yield ("VBlankIntr call before the final callback" + name,
               lines[:entry] + [intr_call] + kept + lines[parent + 1:], early)

    done = lines.index("done|1")
    yield ("missing completion", lines[:done] + lines[done + 1:], ["no done record"])
    yield "done|0", lines[:done] + ["done|0"] + lines[done + 1:], ["got done|0"]
    yield "duplicate done|1", insert(lines, done, ["done|1"], 0, 0), ["got done|1, done|1"]
    yield ("error followed by done|1", insert(lines, done, ["error|injected failure"], 0, 0),
           ["script logged an error: injected failure"])

    for name in test.VBLANK_CALLS:
        # The last call before that menu inside a run whose start was recorded.
        start = lines.index(f"enter|{name}")
        call = max(i for i in range(start, menu) if lines[i] == handler_call[name])
        wrong = f"VBlank call count: {name} run "
        yield f"extra call in a {name} run", insert(lines, call + 1, [lines[call]], 1, 1), [wrong]
        yield (f"missing call in a {name} run",
               shift(lines[:call] + lines[call + 1:], call, -1, -1), [wrong])

    address = int(handler_call["VBlankIntr"].split("|")[1], 16)
    at = lines.index(handler_call["VBlankIntr"], between) + 1
    yield ("call from a new place in VBlankIntr",
           insert(lines, at, [f"vblank|{address + 4:08x}"], 1, 1),
           ["VBlank call count: VBlankIntr run ", "VBlank Random() call sites differ"])
    yield ("VBlank count raised with no call logged", shift(lines, menu, 1, 1),
           ["VBlank call count: menu sample counts"])

    unexplained = "RNG advances outside VBlank differ"
    yield "stray RNG advance", shift(lines, menu, advances=1), [unexplained]
    fields = lines[menu].split("|")
    fields[-1] = f"{advance(0x5EED0001, 100):08x}"
    yield "reseeded RNG", lines[:menu] + ["|".join(fields)] + lines[menu + 1:], [unexplained]
    logic = next(line for line in lines if line.startswith("rand|"))
    yield ("extra battle Random() call", insert(lines, menu, [logic], 0, 1),
           [unexplained, "turn order or Random() calls differ"])

    if scenario in test.LINK_SITES:
        at = next(i for i, line in enumerate(lines)
                  if line.startswith("cursor|") and line.split("|")[2] == "1")
        fields = lines[at].split("|")
        fields[4] = fields[3]  # even writing the old value back is a write
        yield ("broken link guard", lines[:at] + ["|".join(fields)] + lines[at + 1:],
               ["wrote the cursor in a link battle"])


def judge(path, lines, rom, scenario, functions, sites, stock=None):
    """run.py's checks on a log, apart from the screenshot ones."""
    path.write_text("\n".join(lines) + "\n")
    kind = "earthbrown" if Path(rom).name == "pokeearthbrown" else "stock"
    records, result = test.parse(path, functions)
    unfinished = test.completion_problems(result)
    if unfinished:  # run.py judges no further either
        return unfinished, None
    problems = test.cursor_checks(rom, scenario, sites, result.get("cursor", []))[0]
    found, _, seen = test.judge(kind, scenario, records, result)
    problems += found
    if kind != "stock":
        problems += test.compare(scenario, kind, seen, stock)
    return problems, seen


def recorded(args, rom, scenario):
    """One log from a run.py work folder, with the names and helper sites to read it."""
    folder = args.run / f"{rom.replace('/', '_').replace(chr(92), '_')}-{scenario}"
    copy = folder / f"{Path(rom).name}.gba"
    if copy.read_bytes() != (test.REPO / f"{rom}.gba").read_bytes():
        sys.exit(f"{copy} is not {rom}.gba, so {rom}.elf may not match its log")
    functions = test.symbols(args, rom)[1]
    sites = test.call_sites(args, rom)[1]
    return (folder / "run.log").read_text(errors="replace").splitlines(), functions, sites


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--run", type=Path, help="a run.py --workdir; default is the built-in logs")
    parser.add_argument("--rom", default="pokeearthbrown", help="as given to run.py")
    parser.add_argument("--msys", default=r"C:\msys64")
    args = parser.parse_args()

    total = unexpected = 0
    with tempfile.TemporaryDirectory() as temporary:
        path = Path(temporary) / "run.log"
        for scenario in SCENARIOS:
            if args.run:
                stock_log, stock_functions, stock_sites = recorded(args, STOCK, scenario)
                lines, functions, sites = recorded(args, args.rom, scenario)
            else:
                stock_log, stock_functions, stock_sites = builtin(scenario, 0), FUNCTIONS, {}
                # Like EarthBrown: a frame longer than stock, with helpers.
                lines, functions, sites = builtin(scenario, 1), FUNCTIONS, HELPER_SITES
            problems, stock = judge(path, stock_log, STOCK, scenario, stock_functions, stock_sites)
            if problems:
                sys.exit(f"{scenario}: the stock log does not pass: {problems}")
            for name, altered, wanted in controls(scenario, lines, functions):
                problems, _ = judge(path, altered, args.rom, scenario, functions, sites, stock)
                as_wanted = (all(any(text in p for p in problems) for text in wanted)
                             and all(any(text in p for text in wanted) for p in problems))
                total += 1
                unexpected += not as_wanted
                verdict = "FAIL: " + "; ".join(problems) if problems else "PASS"
                print(f"{'ok' if as_wanted else 'UNEXPECTED':<10} {scenario:<17} {name}: {verdict}")
    print(f"{total - unexpected}/{total} controls gave the required verdict")
    sys.exit(1 if unexpected else 0)


if __name__ == "__main__":
    main()
