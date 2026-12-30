#!/usr/bin/env python3
"""Re-judge the logs of an earlier run.py run, then break copies of them.

Reads <workdir>/run-*/run.log and the results.csv of that run. It runs no
emulator or build and writes no file. Each log goes through run.verdict, the
function the live runner uses.
"""
import argparse
import contextlib
import csv
import hashlib
import importlib.util
import io
import sys
from collections import Counter
from pathlib import Path

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
# Loaded under another name: run.py itself imports tests/roamer/run.py as "run".
spec = importlib.util.spec_from_file_location("movedetails_run", HERE / "run.py")
md = importlib.util.module_from_spec(spec)
spec.loader.exec_module(md)

LABELS = ("fr-stock", "eb-prefix", "eb-fixed")
DIFFERENCES = {"stock": 64, "prefix": 64, "fixed": 0}
ROWS_PER_SCREEN = {"summary": 40, "relearner": 40, "tmcase": 7}


def quietly(label, records):
    """run.verdict without its console output, plus that output and the rows."""
    output, rows = io.StringIO(), []
    with contextlib.redirect_stdout(output):
        failed, _, odd = md.verdict(label, records, rows)
    return failed, odd, rows, output.getvalue()


def mutations(records):
    """(name, broken copy, kinds of failure it may cause, text its diagnostic must hold,
    the exact failures where the kind alone is not enough, else None)."""
    def at(match):
        return next(i for i, record in enumerate(records) if match(record))

    def twice(i):
        return records[:i + 1] + [list(records[i])] + records[i + 1:]

    finished, done = at(lambda r: r == ["finished"]), at(lambda r: r == ["done"])
    without_done = records[:done] + records[done + 1:]
    swapped = list(records)
    swapped[finished], swapped[done] = records[done], records[finished]
    for name, broken in (("done removed", without_done),
                         ("done duplicated", twice(done)),
                         ("finished duplicated", twice(finished)),
                         ("finished removed", records[:finished] + records[finished + 1:]),
                         ("done before finished", swapped)):
        yield name, broken, {"marker"}, "completion markers", None
    yield "hits duplicated", twice(at(lambda r: r[0] == "hits")), {"record"}, "second hits record", None
    yield "spitup duplicated", twice(at(lambda r: r[0] == "spitup")), {"record"}, "second spitup record", None
    tm = at(lambda r: r[:2] == ["row", "tmcase"])
    for row in (0, len(md.TMS) + 1):
        broken = list(records)
        broken[tm] = records[tm][:3] + [str(row)] + records[tm][4:]
        # The row is rejected, so its move is then also missing from the TM Case.
        yield f"TM row {row}", broken, {"row", "tmcase"}, f"row {row}: ", None
    # Too few trials, though every hit/miss proportion still looks right.
    for case, move, real, short in (("vitalthrow", "VITAL_THROW", ["24", "24"], ["1", "1"]),
                                    ("pound", "POUND", ["8", "24"], ["1", "2"])):
        hit = at(lambda r: r[:2] == ["hits", case])
        assert records[hit][2:] == real, f"the log's {case} record is {records[hit]}"
        broken = list(records)
        broken[hit] = ["hits", case, *short]
        yield (f"{case} {'/'.join(short)}", broken, {"battle"},
               f"battle    {move:<12} hit {'/'.join(short)} ", [("battle", move)])


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--workdir", default=str(md.REPO / "build" / "movedetails-test"))
    parser.add_argument("--results", help="CSV to compare with (default: <workdir>/results.csv)")
    args = parser.parse_args()
    work = Path(args.workdir)
    logs = {label: work / f"run-{label}" / "run.log" for label in LABELS}

    def hashes():
        return {label: hashlib.sha256(path.read_bytes()).hexdigest() for label, path in logs.items()}

    before, problems, rows, records = hashes(), [], [], {}
    for label, path in logs.items():
        records[label] = [line.split("|") for line in path.read_text(errors="replace").splitlines()]
        failed, odd, found, output = quietly(label, records[label])
        rows += found
        differences = sum(row[-1] == "FAIL" for row in found)
        screens = dict(Counter(row[1] for row in found))
        battle = [line for line in output.splitlines() if line.split()[1:2] == ["battle"]]
        passed = sum(line.endswith("PASS") for line in battle)
        print(f"{label:<10} {len(found)} display verdicts {screens}, {differences} differences, "
              f"battle checks {passed}/{len(battle)}, unexpected {len(odd)}")
        if odd:
            problems.append(f"{label}: unexpected results for {odd}")
        if screens != ROWS_PER_SCREEN or differences != DIFFERENCES[label.split("-")[1]]:
            problems.append(f"{label}: {screens} with {differences} differences")
        if (passed, len(battle)) != (3, 3):
            problems.append(f"{label}: battle checks {passed}/{len(battle)}")

    with open(args.results or work / "results.csv", newline="") as handle:
        archived = list(csv.reader(handle))[1:]
    replayed = [[str(value) for value in row] for row in rows]
    matching = sum(a == b for a, b in zip(archived, replayed))
    print(f"results.csv: {matching} of {len(replayed)} replayed verdicts match {len(archived)} archived rows")
    if not (matching == len(replayed) == len(archived) == 261):
        problems.append("replayed verdicts differ from results.csv")

    for label in ("eb-fixed",):
        for name, broken, kinds, expected, exact in mutations(records[label]):
            untouched = quietly(label, records[label])[1]
            failed, odd, _, output = quietly(label, broken)
            diagnostics = [line for line in output.splitlines() if line.startswith(label) and expected in line]
            ok = not untouched and set(failed) == set(odd) and {k[0] for k in odd} == kinds and len(diagnostics) == 1
            ok = ok and (exact is None or odd == exact)
            print(f"{label:<10} {name:<21} {'rejected' if ok else 'WRONG'}: {' '.join(diagnostics)[11:]}")
            if not ok:
                problems.append(f"{label} {name}: untouched {untouched}, broken {odd}")

    unchanged = hashes() == before
    print(f"raw logs unchanged: {unchanged}")
    if not unchanged:
        problems.append("a raw log changed")
    print("\n".join(problems) if problems else "OK: the archives replay as recorded and every broken copy fails")
    sys.exit(bool(problems))


if __name__ == "__main__":
    main()
