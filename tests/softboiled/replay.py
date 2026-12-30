#!/usr/bin/env python3
"""Replay archived run.py logs and screenshots through the current verdict.

Reads only: no build, no mGBA, nothing written. Also judges the pre-fix logs as
if they were fixed, and damaged copies of a fixed log, which must all fail.

    replay.py [runs folder, default build/softboiled-test/archive/runs]
"""
import copy
import importlib.util
import sys
from pathlib import Path

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("softboiled_run", HERE / "run.py")
test = importlib.util.module_from_spec(spec)
spec.loader.exec_module(test)

TRIGGERS = [name for name, (_, triggers) in test.CASES.items() if triggers]
# build: (label, ROM name)
BUILDS = {
    "Retail 1.1": ("stock", "pokefirered_rev1"),
    "Pre-port EarthBrown": ("prefix", "pokeearthbrown"),
    "Fixed EarthBrown": ("fixed", "pokeearthbrown"),
}


def load(runs, build, scenario):
    label, rom = BUILDS[build]
    folder = runs / f"{label}-{rom}-{scenario}"
    seen = test.parse(folder / "run.log")
    if "error" in seen or "done" not in seen:
        raise SystemExit(f"missing or unfinished archive: {folder}")
    return {"label": label, "folder": folder, "seen": seen}


def replay(runs):
    passed = total = 0
    for build, (label, _) in BUILDS.items():
        good, hashes = 0, set()
        for scenario in test.CASES:
            result = load(runs, build, scenario)
            hashes.add((result["folder"] / "rom.sha1").read_text().split()[0])
            problems, detail = test.judge(label, scenario, result["seen"])
            if label == "fixed":
                for other in ("Retail 1.1", "Pre-port EarthBrown"):
                    more, note = test.compare(scenario, result, load(runs, other, scenario))
                    problems += more
                    detail += f" [{note}]" if note else ""
            good += not problems
            verdict = "FAIL: " + "; ".join(problems) if problems else "PASS"
            print(f"{label:<6} {scenario:<16} {detail}  {verdict}")
        print(f"== {build}: {good}/{len(test.CASES)}, ROM SHA-1 {' '.join(sorted(hashes))}")
        passed += good if len(hashes) == 1 else 0  # one ROM per build
        total += len(test.CASES)
    print(f"== replay: {passed}/{total} passed")
    return passed == total == 3 * len(test.CASES)


def prefix_as_fixed(runs):
    failed, ok = [], True
    for scenario in test.CASES:
        seen = load(runs, "Pre-port EarthBrown", scenario)["seen"]
        problems, _ = test.judge("fixed", scenario, seen)
        if problems:
            failed.append(scenario)
            print(f"pre-port as fixed  {scenario:<16} {'; '.join(problems)}")
            ok &= len(problems) == 1 and "see-through egg frames" in problems[0]
    print(f"== pre-port as fixed: {len(failed)}/{len(TRIGGERS)} trigger cases fail")
    return ok and failed == TRIGGERS


def fading(record):
    return any(egg.split(":")[0] == str(test.FADE_STEP) for egg in record[5].split(","))


def remove_fade(seen):
    seen["f"] = [r for r in seen["f"] if not fading(r)]


def remove_middle(seen):
    at = [i for i, r in enumerate(seen["f"]) if fading(r)]
    del seen["f"][at[len(at) // 2]]


def zero_blend(seen):
    for record in seen["f"]:
        if fading(record):
            record[2] = record[3] = "0"


def see_through_before_fade(seen):
    """Leave blending on for the one frame before the fade starts."""
    record = seen["f"][next(i for i, r in enumerate(seen["f"]) if fading(r)) - 1]
    record[2], record[3] = str(test.FADE_BLEND), str(8 | 8 << 8)


def delay_level(seen):
    """Hold one fade level two records longer than retail does."""
    at = [i for i, r in enumerate(seen["f"]) if fading(r)]
    change = [i for i in at[1:] if seen["f"][i][3] != seen["f"][i - 1][3]][8]
    for i in (change, change + 1):
        seen["f"][i][2:4] = seen["f"][change - 1][2:4]


def negative_controls(runs):
    ok = True
    original = load(runs, "Fixed EarthBrown", "brick-break")["seen"]
    ok &= not test.judge("fixed", "brick-break", original)[0]
    print(f"original       brick-break  {'PASS' if ok else 'FAIL'}")
    for mutate, wanted in ((remove_fade, "shell fade"), (remove_middle, "shell fade"),
                           (zero_blend, "shell fade"), (see_through_before_fade, "1 see-through"),
                           (delay_level, "shell fade timing")):
        seen = copy.deepcopy(original)
        mutate(seen)
        problems, _ = test.judge("fixed", "brick-break", seen)
        print(f"{mutate.__name__:<24} FAIL: {'; '.join(problems)}")
        ok &= len(problems) == 1 and problems[0].startswith(wanted)
    print(f"== negative controls {'each fail only the expected check' if ok else 'WRONG'}")
    return ok


def main():
    runs = Path(sys.argv[1]) if len(sys.argv) > 1 else test.REPO / "build" / "softboiled-test" / "archive" / "runs"
    results = [replay(runs), prefix_as_fixed(runs), negative_controls(runs)]
    sys.exit(0 if all(results) else 1)


if __name__ == "__main__":
    main()
