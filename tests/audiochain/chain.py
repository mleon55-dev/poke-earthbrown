#!/usr/bin/env python3
"""Help melodies and Thunder/Thunderbolt in one boot.

tests/helpmelody and tests/thunderaudio each start a new game per case. This run
keeps one console on through both: Help is opened and closed during the
Jigglypuff and Poke Flute melodies before, between and after a Thunder and a
Thunderbolt battle with battle effects on, each held at the first track clear of
its first move. It does not replace either suite.

Each ROM is one boot and is given the build it is expected to behave as:

  stock     FireRed 1.1                          melodies lost, notes stuck
  prefix    EarthBrown before either fix         melodies lost, notes stuck
  thunder   EarthBrown with the Thunder fix      melodies lost, clean
  combined  EarthBrown with both fixes           melodies kept, clean

  python tests/audiochain/chain.py --workdir <new folder> --roms \\
      stock=<folder>/pokefirered_rev1 prefix=<folder>/pokeearthbrown \\
      thunder=<folder>/pokeearthbrown combined=pokeearthbrown
  python -B tests/audiochain/chain.py --workdir <that folder> --rejudge --roms ...

ROM paths are without extension, relative to the repository or absolute, with
the .elf beside them. Every log is also judged against the other three
expectations and must fail those that differ from its own (stock and prefix
expect the same thing), and damaged copies of it must fail its own. --rejudge
does all of that without mGBA and writes nothing. It first checks the folder's
manifest.json against the given ROM and ELF files and each selected build's log
and screenshots, and does not judge a build whose files differ from the record.
test_verdicts.py holds the controls for these checks.
"""
import argparse
import hashlib
import importlib.util
import itertools
import json
import shutil
import subprocess
import sys
import time
from pathlib import Path

sys.dont_write_bytecode = True  # a replay writes nothing, not even the suites' bytecode
HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
sys.path.insert(0, str(HERE.parent / "roamer"))
sys.path.append(str(HERE.parent))
import scratch  # noqa: E402


def load_module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


thunder = load_module("thunderaudio_run", HERE.parent / "thunderaudio" / "run.py")
melody = load_module("helpmelody_run", HERE.parent / "helpmelody" / "run.py")

# expectation: (melodies survive Help, no stuck notes)
BUILDS = {"stock": (False, False), "prefix": (False, False), "thunder": (False, True), "combined": (True, True)}
# step: (full melody clock, event). The clocks are tests/helpmelody's no-Help values.
HELP_STEPS = {"jigglypuff1": (386, "released"), "flute1": (341, "status:0"),
              "jigglypuff2": (386, "released"), "flute2": (341, "status:0")}
BATTLES = {"thunder": "SE1", "thunderbolt": "SE2"}  # step: player of the move's first track clear
ORDER = ["jigglypuff1", "flute1", "thunder", "jigglypuff2", "thunderbolt", "flute2", "final"]
FIRST, LAST = "setup|started|1", "all|done|1"
MARKER_STEPS = {kind: step for step, kind, _ in (FIRST.split("|"), LAST.split("|"))}
# Record kinds chain_test.lua writes, with their field counts. "error" takes any.
KINDS = {"started": 1, "help": 8, "snap": 3, "battle_effects": 1, "imm": 7, "held": 7, "resumed": 2,
         "orphan": 4, "outcome": 1, "walk": 1, "bgm": 1, "se": 2, "pcm": 1, "done": 1}


def parse(text):
    """{step: {kind: [fields, ...]}}, with the hold order as logged and the malformed lines."""
    steps, holds, bad = {}, {}, []
    for line in text.splitlines():
        fields = line.split("|")
        if len(fields) < 3 or (fields[1] != "error" and KINDS.get(fields[1]) != len(fields) - 2):
            bad.append(line)
            continue
        step, kind, rest = fields[0], fields[1], fields[2:]
        steps.setdefault(step, {}).setdefault(kind, []).append(rest)
        if kind in ("held", "resumed"):
            holds.setdefault(step, []).append(kind)
    return steps, holds, bad


def order_problems(text):
    """The start comes first, the finish last, and each step is one block between them.

    No other step may record a start or a finish.
    """
    lines = text.splitlines()
    problems = [f"wanted exactly one {record} record, got {lines.count(record)}"
                for record in (FIRST, LAST) if lines.count(record) != 1]
    if lines and lines[0] != FIRST:
        problems.append(f"first record is {lines[0]!r}, wanted {FIRST!r}")
    if lines and lines[-1] != LAST:
        problems.append(f"last record is {lines[-1]!r}, wanted {LAST!r}")
    for line in lines:
        step, kind = [*line.split("|"), ""][:2]
        if kind in MARKER_STEPS and step != MARKER_STEPS[kind]:
            problems.append(f"misplaced {kind} marker in step {step}: {line!r}, "
                            f"only step {MARKER_STEPS[kind]} may record it")
    names = (line.split("|")[0] for line in lines if line not in (FIRST, LAST))
    blocks = [name for name, _ in itertools.groupby(names)]
    if blocks != ORDER:
        problems.append(f"steps are not contiguous blocks in the declared order: {blocks}, wanted {ORDER}")
    return problems


def one(records, kind, length):
    rows = records.get(kind, [])
    if len(rows) != 1 or len(rows[0]) != length:
        raise ValueError(f"wanted exactly one {kind} record of {length} field(s), got {rows}")
    return rows[0]


def snap(records, label):
    rows = [row for row in records.get("snap", []) if row[0] == label]
    if len(rows) != 1 or len(rows[0]) != 3:
        raise ValueError(f"wanted exactly one {label} snapshot, got {rows}")
    return int(rows[0][1]), int(rows[0][2])


def help_problems(step, records, kept, clean):
    full, event = HELP_STEPS[step]
    entries, frames, at_entry, at_exit, top, in_help, after, got = one(records, "help", 8)
    entries, frames, at_entry, at_exit, top, in_help, after = map(
        int, (entries, frames, at_entry, at_exit, top, in_help, after))
    problems = []
    if entries != 1 or frames < 60:
        problems.append(f"Help was open {entries} time(s) for {frames} frames")
    if at_entry <= 0 or at_exit != at_entry:
        problems.append(f"melody clock {at_entry} at Help entry, {at_exit} at exit")
    if in_help:
        problems.append(f"melody sounded for {in_help} frames inside Help")
    if got != event:
        problems.append(f"event ended {got}, wanted {event}")
    if kept and not (abs(top - full) <= 2 and after > 0):
        problems.append(f"melody not resumed: clock {top} of {full}, {after} frames after Help")
    if not kept and not (top < full - 2 and after == 0):
        problems.append(f"expected a lost melody: clock {top} of {full}, {after} frames after Help")
    if clean and (records.get("orphan") or snap(records, "after") != (0, 0)):
        problems.append("orphaned channel during or after the melody")
    return problems, f"entry={at_entry} exit={at_exit} max={top}/{full} heard_after={after}"


def battle_problems(step, records, order, clean):
    seen = {"held": records.get("held", []), "resumed": records.get("resumed", []),
            "imm": records.get("imm", []), "hold_order": order}
    problems = thunder.hold_problems("clean" if clean else "stuck", "1", seen)
    injected = [row for row in seen["imm"] if row[-1] == "1"]
    for name, rows in (("held", seen["held"]), ("injected track-clear", injected)):
        problems += [f"{name} record is on {row[3]}, wanted {BATTLES[step]}"
                     for row in rows if row[3] != BATTLES[step]]
    if one(records, "battle_effects", 1) != ["on"]:
        problems.append("battle effects were not on")
    if one(records, "outcome", 1) != ["1"]:
        problems.append("the battle was not won")
    if one(records, "walk", 1) != ["1"]:
        problems.append("the player could not walk afterwards")
    if int(one(records, "bgm", 1)[0]) <= 0:
        problems.append("field music clock did not advance")
    if one(records, "se", 2) != ["1", "1"]:
        problems.append("a new sound effect did not start and end")
    orphaned, looped = snap(records, "field")
    sightings = [row for row in records.get("orphan", []) if row[-1] == "1"]
    if clean and (records.get("orphan") or orphaned or looped
                  or snap(records, "menu1") != (0, 0) or snap(records, "menu2") != (0, 0)):
        problems.append(f"orphaned channels: {orphaned} in the field, sightings {records.get('orphan')}")
    if not clean and not (looped > 0 and sightings):
        problems.append(f"expected a stuck looped note: {looped} in the field, sightings {sightings}")
    held = seen["held"][0] if seen["held"] else ["?"] * 7
    return problems, f"held={held[3]}[{held[4]}] lock={held[5]} field_orphans={orphaned} looped={looped}"


def judge(build, text):
    """(problems, one line of detail per step) for a log against one expectation."""
    kept, clean = BUILDS[build]
    steps, holds, bad = parse(text)
    problems, detail = [], []
    if bad:
        problems.append(f"malformed log records: {bad[:3]}")
    errors = [row for records in steps.values() for row in records.get("error", [])]
    if errors:
        problems.append(f"the script reported an error: {errors}")
    misplaced = order_problems(text)
    if misplaced:
        return problems + misplaced, detail
    for step in ORDER[:-1]:
        try:
            found, line = (battle_problems(step, steps[step], holds.get(step, []), clean) if step in BATTLES
                           else help_problems(step, steps[step], kept, clean))
        except (ValueError, KeyError, IndexError) as error:
            found, line = [f"evidence missing or malformed: {error}"], ""
        problems += [f"{step}: {problem}" for problem in found]
        detail.append(f"{step:<12} {line}")
    try:
        orphaned, looped = snap(steps["final"], "silenced")
        peak = int(one(steps["final"], "pcm", 1)[0])
        detail.append(f"final        orphans={orphaned} looped={looped} pcm_peak={peak}")
        if clean and (orphaned or looped or peak or steps["final"].get("orphan")):
            problems.append(f"final: {orphaned} orphaned channel(s), {looped} looped, PCM peak {peak}")
    except (ValueError, KeyError) as error:
        problems.append(f"final: evidence missing or malformed: {error}")
    return problems, detail


def damaged(text, clean):
    """(label, damaged copy) pairs that every expectation must reject."""
    lines = text.splitlines()

    def drop(prefix):
        index = next(i for i, line in enumerate(lines) if line.startswith(prefix))
        return "\n".join(lines[:index] + lines[index + 1:])

    def edit(prefix, field, value):
        index = next(i for i, line in enumerate(lines) if line.startswith(prefix))
        fields = lines[index].split("|")
        fields[field] = value
        return "\n".join(lines[:index] + ["|".join(fields)] + lines[index + 1:])

    yield "finish removed", drop("all|done|")
    yield "finish repeated", text + "all|done|1\n"
    yield "script error", text + "all|error|injected\n"
    yield "stray line", text + "stray\n"
    for step in HELP_STEPS:
        yield f"{step} Help record removed", drop(f"{step}|help|")
        yield f"{step} sounded inside Help", edit(f"{step}|help|", 7, "5")
    for step in BATTLES:
        yield f"{step} hold removed", drop(f"{step}|held|")
        yield f"{step} resume removed", drop(f"{step}|resumed|")
        yield f"{step} wrong lock", edit(f"{step}|held|", 7, "68736d53" if clean else "68736d54")
        yield f"{step} held on BGM", edit(f"{step}|held|", 5, "BGM")
        yield f"{step} effects off", edit(f"{step}|battle_effects|", 2, "off")
        yield f"{step} no new effect", edit(f"{step}|se|", 2, "0")
    yield "final snapshot removed", drop("final|snap|silenced")


def symbols(args, rom):
    """Both suites' symbol lookups, each with its own rule for repeated names."""
    table, sites, clear, _ = thunder.symbols(args, str(rom))
    return {**table, **melody.symbols(args, rom)}, sites, clear


def run_one(args, work, mgba, label, rom, stub, spin):
    sym, sites, clear = symbols(args, rom)
    folder = work / label
    folder.mkdir()  # fails rather than reuse a run's evidence
    path = Path(shutil.copy(f"{rom}.gba", folder))
    log, script = folder / "run.log", folder / "autorun.lua"
    cfg = (f"local CFG = {{log=[[{log}]], dir=[[{folder.as_posix()}]], clear={clear}, inverse={thunder.INVERSE}, "
           f"maps={melody.lua_table(melody.map_ids())}, stub={{{','.join(map(str, stub))}}}, "
           f"spin={{{','.join(map(str, spin))}}}, sym={melody.lua_table(sym)}, "
           f"sites={{{','.join(f'{k}={{{a},{b}}}' for k, (a, b) in sites.items())}}}}}\n")
    script.write_text(cfg + (HERE / "chain_test.lua").read_text())
    (mgba.parent / "qt.ini").write_text(thunder.autorun_entry(script))
    command = [str(mgba)]
    for option in ("videoSync=0", "audioSync=0", "mute=1", "fpsTarget=600"):
        command += ["-C", option]
    process = subprocess.Popen(command + [str(path)])
    try:
        deadline = time.time() + args.timeout
        while time.time() < deadline and process.poll() is None:
            if log.exists() and "all|done|1" in log.read_text(errors="replace"):
                break
            time.sleep(0.5)
    finally:
        if process.poll() is None:
            process.kill()  # only the mGBA process started here
            process.wait(timeout=30)
    path.unlink()  # the ROM is identified by its hash in manifest.json


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def screenshots():
    """The screenshots a finished boot takes."""
    return (["setup-help-open", "setup-help-closed"]
            + [f"{step}-{shot}" for step in HELP_STEPS for shot in ("help-open", "help-closed", "end")]
            + [f"{step}-{shot}" for step in BATTLES for shot in ("menu1", "menu2", "field")])


def file_problems(path, name, wanted, record):
    if not path.is_file():
        return [f"{name}: file is missing (recorded as {record})"]
    found = digest(path)
    if found != wanted:
        return [f"{name}: sha256 {found[:16]} does not match {record} {str(wanted)[:16]}"]
    return []


def archive_problems(work, label, rom):
    """(problems, recorded files) for one build's binaries, log and screenshots."""
    manifest_path = work / "manifest.json"
    try:
        manifest = json.loads(manifest_path.read_text())
        binaries = {suffix: manifest["roms"][label][f"{suffix}_sha256"] for suffix in ("gba", "elf")}
        recorded = {name: sha for name, sha in manifest["files"].items() if name.startswith(f"{label}/")}
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as error:
        return [f"{manifest_path}: unreadable, or no record for this build ({type(error).__name__}: {error})"], 0
    problems = []
    for suffix, wanted in binaries.items():
        path = Path(f"{rom}.{suffix}")
        problems += file_problems(path, path, wanted, f"roms.{label}.{suffix}_sha256")
    required = {f"{label}/run.log", *(f"{label}/{name}.png" for name in screenshots())}
    present = {path.relative_to(work).as_posix()
               for pattern in ("run.log", "*.png") for path in (work / label).glob(pattern)}
    problems += [f"manifest has no record of {name}" for name in sorted(required - set(recorded))]
    problems += [f"{name}: not in the manifest" for name in sorted(present - set(recorded) - required)]
    for name, wanted in sorted(recorded.items()):
        problems += file_problems(work / name, name, wanted, "the manifest's files entry")
    return problems, len(recorded)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--mgba", default=r"C:\mGBA-0.11.0", help="copied into the work folder, never written to")
    parser.add_argument("--msys", default=r"C:\msys64")
    parser.add_argument("--workdir", required=True, type=Path, help="new or empty, and outside %%TEMP%%")
    parser.add_argument("--roms", nargs="+", required=True, help="label=path without extension")
    parser.add_argument("--rejudge", action="store_true", help="judge the logs already there; no mGBA")
    parser.add_argument("--timeout", type=int, default=900, help="seconds per mGBA run")
    args = parser.parse_args()
    roms = {}
    for spec in args.roms:
        label, _, name = spec.partition("=")
        if label not in BUILDS or label in roms or not name:
            parser.error(f"unknown or repeated build in {spec}")
        roms[label] = (REPO / name).resolve()
    work = args.workdir.resolve()

    if not args.rejudge:
        if work.exists() and any(work.iterdir()):
            sys.exit(f"refusing populated work folder {work}")
        work.mkdir(parents=True, exist_ok=True)
        shutil.copytree(args.mgba, work / "mgba")
        mgba = work / "mgba" / "mGBA.exe"
        if not (work / "mgba" / "portable.ini").exists():
            sys.exit(f"{work / 'mgba'} has no portable.ini, so mGBA would not use its own qt.ini")
        stub, spin = thunder.build_stub(args, work), thunder.build_spin(args, work)
        script = (HERE / "chain_test.lua").read_text()
        for label, rom in roms.items():
            moved = thunder.relocate_stub(stub, symbols(args, rom)[0]["gMain"])
            scratch.preflight("audiochain", [str(rom)], script, stub=moved,
                              sizes={"SPIN": len(spin), "SPIN_MAILBOX": thunder.SPIN_MAILBOX_SIZE})
        manifest = {"roms": {label: {"gba_sha256": digest(f"{rom}.gba"), "elf_sha256": digest(f"{rom}.elf")}
                             for label, rom in roms.items()},
                    "sources": {name: digest(HERE / name) for name in ("chain.py", "chain_test.lua")}}
        (work / "manifest.json").write_text(json.dumps(manifest, indent=1))
        for label, rom in roms.items():
            run_one(args, work, mgba, label, rom, thunder.relocate_stub(stub, symbols(args, rom)[0]["gMain"]), spin)

    failed = 0
    for label, rom in roms.items():
        recorded = None
        if args.rejudge:
            found, recorded = archive_problems(work, label, rom)
            if found:
                failed += 1
                for problem in found:
                    print(f"{label}: FAIL: archive: {problem}")
                continue
        log = work / label / "run.log"
        text = log.read_text(errors="replace") if log.exists() else ""
        problems, detail = judge(label, text)
        failed += bool(problems)
        print(f"{label}: {'FAIL: ' + '; '.join(problems) if problems else 'PASS'}")
        if recorded is not None:
            print(f"    archive      gba, elf and {recorded} recorded files match manifest.json")
        for line in detail:
            print(f"    {line}")
        if problems:
            continue
        for other in BUILDS:
            passes = not judge(other, text)[0]
            wanted = BUILDS[other] == BUILDS[label]
            failed += passes != wanted
            print(f"  cross {label} log judged as {other}: {'passes' if passes else 'rejected'}"
                  f"{'' if passes == wanted else '  <- UNEXPECTED'}")
        copies = list(damaged(text, BUILDS[label][1]))
        accepted = [name for name, copy in copies if not judge(label, copy + "\n")[0]]
        failed += len(accepted)
        print(f"  {label}: {len(copies)} damaged copies, {len(copies) - len(accepted)} rejected"
              f"{'; ACCEPTED: ' + ', '.join(accepted) if accepted else ''}")

    if not args.rejudge:
        manifest = json.loads((work / "manifest.json").read_text())
        manifest["files"] = {path.relative_to(work).as_posix(): digest(path)
                             for pattern in ("*/run.log", "*/*.png") for path in sorted(work.glob(pattern))}
        (work / "manifest.json").write_text(json.dumps(manifest, indent=1))
    print(f"\n{len(roms)} boot(s), {failed} unexpected result(s)")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
