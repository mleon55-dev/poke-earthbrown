#!/usr/bin/env python3
"""Judge an archived helpmelody run again and break its logs in memory.

This only reads: nothing is built, mGBA is not started and nothing is written.
It checks the archive against its manifest, judges all 117 logs with run.py's
expectations, then damages readings in memory to check that each mistake is
caught with its own diagnostic.

  python tests/helpmelody/replay.py --archive <run.py work folder>
"""
import argparse
import importlib.util
import json
import sys
from pathlib import Path

sys.dont_write_bytecode = True  # leave no __pycache__ beside the tests
HERE = Path(__file__).resolve().parent
# Loaded by path: the roamer test that run.py imports from is also named "run".
_spec = importlib.util.spec_from_file_location("helpmelody_run", HERE / "run.py")
runner = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(runner)

VERDICTS = 117  # 39 scenarios on each of stock, prefix and fixed
REPRODUCTIONS = 27  # per build without the fix: runs where the melody must be lost


class Archive:
    def __init__(self, folder):
        self.folder = folder

    def text(self, label, scenario):
        log = self.folder / label / scenario / "run.log"
        return log.read_text(errors="replace") if log.exists() else ""

    def readings(self, label, scenario):
        """The run, its own build's run without Help and stock's run without Help."""
        result = runner.parse(self.text(label, scenario))
        if runner.SCENARIOS[scenario][0] == "ordinary":
            return result, None, None
        base = runner.baseline(scenario)
        return result, runner.parse(self.text(label, base)), runner.parse(self.text("stock", base))


def digests(folder):
    return {path.relative_to(folder).as_posix(): runner.digest(path) for path in sorted(folder.rglob("run.log"))}


def manifest_problems(folder):
    path = folder / "manifest.json"
    if not path.exists():
        return [f"no manifest.json in {folder}"]
    manifest = json.loads(path.read_text())
    problems = []
    if not manifest.get("complete"):
        problems.append("the archived run did not complete")
    if sorted(manifest.get("roms", {})) != sorted(runner.BUILDS):
        problems.append(f"the archive holds builds {sorted(manifest.get('roms', {}))}")
    recorded, found = manifest.get("logs", {}), digests(folder)
    problems += [f"log missing: {name}" for name in recorded if name not in found]
    problems += [f"log not in the manifest: {name}" for name in found if name not in recorded]
    problems += [f"log changed since the run: {name}" for name in recorded
                 if name in found and found[name] != recorded[name]]
    if len(recorded) != VERDICTS:
        problems.append(f"the manifest lists {len(recorded)} logs, wanted {VERDICTS}")
    for name, value in manifest.get("screenshots", {}).items():
        image = folder / name
        if not image.exists() or runner.digest(image) != value:
            problems.append(f"screenshot missing or changed: {name}")
    return problems


def replay(archive):
    total, failed = 0, 0
    for label in runner.BUILDS:
        passed, reproduced = 0, 0
        for scenario in runner.SCENARIOS:
            problems = runner.judge(label, scenario, *archive.readings(label, scenario))
            total += 1
            if problems:
                failed += 1
                print(f"  FAIL {label} {scenario}: {'; '.join(problems)}")
            else:
                passed += 1
                reproduced += runner.reproduces(label, scenario)
        wanted = 0 if label == "fixed" else REPRODUCTIONS
        if reproduced != wanted:
            failed += 1
            print(f"  FAIL {label}: {reproduced} expected reproductions, wanted {wanted}")
        print(f"{label:7} {passed}/{len(runner.SCENARIOS)} as expected, {reproduced} of them reproducing the fault")
    print(f"{total} verdicts, {failed} failure(s)")
    if total != VERDICTS:
        print(f"FAIL: expected {VERDICTS} verdicts")
        failed += 1
    return failed


def without(key):
    return lambda result, reference: {name: value for name, value in result.items() if name != key}


def with_values(**values):
    return lambda result, reference: {**result, **values}


def controls(archive):
    """(title, build, scenario, make broken readings, wanted diagnostics).

    The edit and the diagnostics are given the unbroken run and its run without
    Help, so that a diagnostic can name the numbers that log really holds.
    """
    once = archive.readings("fixed", "flute_field-once")[0]

    def advanced(result, reference):
        return {**result, "melody_clock_at_exit": str(int(result["melody_clock_at_entry"]) + 7)}

    def advanced_text(result, reference):
        entry = int(result["melody_clock_at_entry"])
        return [f"melody clock at Help exit is {entry + 7}, wanted {entry} ({entry} at entry)"]

    def text(*messages):
        return lambda result, reference: list(messages)

    # The controls carried over from FireLeaf, all on the fixed build.
    carried = [
        ("short once log used as the long run", "flute_field-long", lambda r, ref: dict(once),
         lambda r, ref: [f"help_frames={once['help_frames']} wanted at least 900"]),
        ("missing Help duration", "flute_field-long", without("help_frames"),
         text("missing reading help_frames")),
        ("malformed Help duration", "flute_field-long", with_values(help_frames="9x6"),
         text("malformed reading help_frames='9x6'")),
        ("Help one frame short", "flute_field-long", with_values(help_frames="899"),
         text("help_frames=899 wanted at least 900")),
        ("wrong clock reading", "jigglypuff-once", with_values(melody_max_clock="300"),
         lambda r, ref: [f"melody_max_clock=300, {ref['melody_max_clock']} without Help"]),
        ("missing clock reading", "jigglypuff-once", without("melody_max_clock"),
         text("missing reading melody_max_clock")),
        ("missing Help exit clock", "flute_field-once", without("melody_clock_at_exit"),
         text("missing reading melody_clock_at_exit")),
        ("malformed clock reading", "jigglypuff-once", with_values(melody_max_clock="3x"),
         text("malformed reading melody_max_clock='3x'")),
        ("clock advanced during Help", "flute_field-once", advanced, advanced_text),
        ("one entry where two are due", "jigglypuff-twice", with_values(help_entries="1"),
         text("help_entries=1 wanted 2")),
        ("Help in a no-Help control", "jigglypuff-none", with_values(help_entries="1"),
         text("help_entries=1 wanted 0")),
        ("menu sound on SE2", "jigglypuff-nav", with_values(blip_frames_se2="10"),
         text("menu sound on SE2 for 10 frames")),
        ("Snorlax without a battle", "snorlax-once", with_values(event="released"),
         text("event=released wanted battle")),
        ("item fanfare resumes", "other_fanfare-once",
         with_values(melody_audible_after_help="40", melody_resume_after_close="1", melody_max_clock="182"),
         text("melody_audible_after_help=40 wanted 0", "melody_resume_after_close=1 wanted never")),
    ]
    rows = [(title, "fixed", scenario, change, wanted) for title, scenario, change, wanted in carried]

    # Added for EarthBrown.
    rows += [
        ("menu sound missing from SE1", "fixed", "jigglypuff-nav", with_values(blip_frames_se1="0"),
         text("no menu sound on SE1")),
        ("no melody at Help entry", "fixed", "flute_field-once", with_values(melody_clock_at_entry="-1"),
         text("no melody on SE2 when Help opened")),
        ("more than a held note lost", "fixed", "flute_field-once", with_values(melody_sound_frames="0-59"),
         lambda r, ref: [f"{len(runner.spans(ref['melody_sound_frames']) - runner.spans('0-59'))} "
                         "frames of the melody missing"]),
        ("flute leaves the sleeper asleep", "fixed", "flute_field-once", with_values(event="status:3"),
         text("event=status:3 wanted status:0")),
        ("silent run without Help", "fixed", "jigglypuff-none", with_values(melody_sound_frames=""),
         text("no melody sounded without Help")),
        ("Jigglypuff clock off the published value", "fixed", "jigglypuff-none", with_values(melody_max_clock="300"),
         text("melody_max_clock=300, published 386")),
        ("no-Help clock differs from stock", "fixed", "flute_field-none", with_values(melody_max_clock="1"),
         lambda r, ref: [f"melody_max_clock=1 differs from stock's {r['melody_max_clock']}"]),
        ("menu sound stays on SE1 without a melody", "fixed", "ordinary",
         with_values(closed2_se2="SE_HELP_CLOSE:ended"),
         text("closed2_se2=SE_HELP_CLOSE:ended, wanted SE_SELECT on SE2")),
        ("map music left quiet", "fixed", "ordinary", with_values(closed1_bgm_vol="1"),
         lambda r, ref: [f"closed1_bgm_vol=1 wanted {r['before_bgm_vol']}"]),
        ("pre-port run passed off as fixed", "fixed", "jigglypuff-once",
         lambda r, ref: archive.readings("prefix", "jigglypuff-once")[0], text("melody not heard after Help")),
        ("fixed run passed off as pre-port", "prefix", "jigglypuff-once",
         lambda r, ref: archive.readings("fixed", "jigglypuff-once")[0],
         lambda r, ref: ["melody_resume_after_close="
                         f"{archive.readings('fixed', 'jigglypuff-once')[0]['melody_resume_after_close']} wanted never"]),
        ("stock menu sound missing from SE2", "stock", "jigglypuff-nav", with_values(blip_frames_se2="0"),
         text("no menu sound on SE2")),
    ]
    return rows


def log_controls(archive):
    """(title, the fixed flute_field-once log damaged as text, wanted diagnostic)."""
    good = archive.text("fixed", "flute_field-once")
    return [
        ("repeated reading", good + "help_entries=1\n", "duplicate reading help_entries"),
        ("logged error", good + "error=injected control error\n", "injected control error"),
        ("run that did not finish", good.replace("done=1\n", ""), "did not finish"),
        ("repeated finish", good + "done=1\n", "duplicate reading done"),
        ("stray line", good + "stray\n", "malformed log line 'stray'"),
        ("case never reached", "", "script never ran"),
    ]


def negative_controls(archive):
    total, failed = 0, 0
    print("\nNegative controls (in memory):")

    def report(title, before, after, wanted):
        nonlocal total, failed
        caught = not before and all(message in after for message in wanted)
        total += 1
        failed += not caught
        print(f"  {'caught' if caught else 'NOT CAUGHT'}  {title}: {'; '.join(after) or 'passed'}"
              + (f" (unbroken log: {'; '.join(before)})" if before else ""))

    for title, label, scenario, change, wanted in controls(archive):
        try:
            result, reference, stock = archive.readings(label, scenario)
            before = runner.judge(label, scenario, result, reference, stock)
            broken = change(dict(result), reference)
            # A run without Help is its own reference.
            other = broken if scenario == runner.baseline(scenario) and reference is not None else reference
            after = runner.judge(label, scenario, broken, other, stock)
            report(f"{label} {scenario}, {title}", before, after, wanted(result, reference))
        except (KeyError, ValueError, TypeError) as error:
            report(f"{label} {scenario}, {title}", [f"control could not be built: {error!r}"], [], [])

    result, reference, stock = archive.readings("fixed", "flute_field-once")
    before = runner.judge("fixed", "flute_field-once", result, reference, stock)
    for title, damaged, wanted in log_controls(archive):
        after = runner.judge("fixed", "flute_field-once", runner.parse(damaged), reference, stock)
        report(f"fixed flute_field-once, {title}", before, after, [wanted])
    report("fixed flute_field-once, missing run without Help", before,
           runner.judge("fixed", "flute_field-once", result, runner.parse(""), stock),
           ["no run without Help to compare with"])
    print(f"{total} controls, {total - failed} caught")
    return failed


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--archive", required=True)
    folder = Path(parser.parse_args().archive).resolve()

    original = digests(folder)
    problems = manifest_problems(folder)
    for problem in problems:
        print(f"FAIL manifest: {problem}")
    archive = Archive(folder)
    failed = len(problems) + replay(archive) + negative_controls(archive)
    changed = digests(folder) != original
    print(f"\n{len(original)} archived logs, {'CHANGED' if changed else 'unchanged'} by this replay")
    sys.exit("replay failed" if failed or changed else 0)


if __name__ == "__main__":
    main()
