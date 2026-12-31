#!/usr/bin/env python3
"""Rejudge a finished thunderaudio matrix and run its negative controls. No emulator.

    python tests/thunderaudio/replay.py --out build/thunderaudio-replay
        --stuck build/thunderaudio-roms/stock/pokefirered_rev1 build/thunderaudio-roms/prefix/pokeearthbrown
        --clean build/thunderaudio-roms/fixed/pokeearthbrown

The ROM paths are the ones given to run.py, with their .elf beside them. Every
one of the 56 cases must have a log. A forced case with no hold record is listed
as UNREACHED, apart from passes and failures, and fails the replay like them.
check_verdicts.py then damages copies of each passing log. The logs are only read.
The replay also fails, naming the ROM and case, when check_verdicts.py exits
nonzero, does not end its report with its one success footer, or does not give
each copy the case
calls for exactly one verdict: PASS for the unchanged copy, FAIL for a damaged
one. The summary counts the hold-player and hold-order
controls as "player and order", the completion and other battle-hold controls as
"added" and the rest as "earlier".
"""
import argparse
import collections
import hashlib
import importlib.util
import re
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent

spec = importlib.util.spec_from_file_location("thunderaudio_run", HERE / "run.py")
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)
spec = importlib.util.spec_from_file_location("thunderaudio_check", HERE / "check_verdicts.py")
checker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(checker)


def digest(logs):
    return {str(log): hashlib.sha256(log.read_bytes()).hexdigest() for log in logs if log.exists()}


def state(seen):
    orphaned, looped = seen["snap"]["silenced"][:2]
    return "stuck-pcm" if looped else "stuck-psg" if orphaned else "silent"


def report_problems(lines, expected):
    """What keeps the checker's report from judging each expected copy once."""
    footer, rows, problems = f"0 {checker.FINISHED}", [], []
    footers = lines.count(footer)
    if footers != 1:
        problems.append("duplicate successful footer" if footers else "no successful footer")
    elif lines[-1] != footer:
        problems.append("misplaced successful footer")
    for line in lines:
        if line == footer:
            continue
        row = re.fullmatch(r"(\S+) +(PASS|FAIL: .*)", line)
        if row:
            rows.append((row[1], row[2], line))
        else:
            problems.append(f"unreadable line {line!r}")
    seen = collections.Counter(label for label, _, _ in rows)
    wrong = [line for label, status, line in rows if label in expected
             and ((status == "PASS") != (label == "unchanged") or line.endswith("<- UNEXPECTED"))]
    for kind, found in (("missing", [label for label in expected if label not in seen]),
                        ("duplicate", [label for label in seen if seen[label] > 1]),
                        ("unknown", [label for label in seen if label not in expected]),
                        ("wrong", wrong)):
        if found:
            problems.append(f"{kind} verdicts: {', '.join(found)}")
    return problems


def controls(args, rom, expect, case, log):
    """Damaged copies of one passing log: (labels judged, problem)."""
    fade = case.startswith("fade")
    command = [sys.executable, "-B", str(HERE / "check_verdicts.py"), str(log), "--case", case,
               "--out", str(args.out / "controls" / log.parent.name), "--expect", expect, "--msys", args.msys]
    if fade:
        command += ["--rom", rom]
    # Listed from the log itself, never from what the checker reports.
    try:
        expected = [label for label, _, _ in checker.copies(case, expect, checker.read_log(log))]
    except (AssertionError, TypeError) as error:
        return [], f"the expected verdicts could not be listed: {error}"
    done = subprocess.run(command, capture_output=True, text=True)
    lines = done.stdout.splitlines()
    rows = [line.split()[0] for line in lines if re.match(r"\S+ +(PASS|FAIL)", line)]
    problems = report_problems(lines, expected)
    if done.returncode == 0 and not problems:
        return rows, None
    problems += done.stderr.strip().splitlines()[-1:]
    return rows, f"the checker exited {done.returncode} after {len(rows)} verdict(s): {'; '.join(problems) or 'no diagnostic'}"


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--stuck", nargs="+", default=[], help="stock and pre-fix ROMs")
    parser.add_argument("--clean", nargs="+", default=[], help="fixed ROMs")
    parser.add_argument("--workdir", type=Path, default=runner.REPO / "build" / "thunderaudio-test")
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--msys", default=r"C:\msys64")
    args = parser.parse_args()
    groups = [(rom, "stuck") for rom in args.stuck] + [(rom, "clean") for rom in args.clean]
    if not groups:
        parser.error("name at least one ROM with --stuck or --clean")

    def folder(rom, case):
        return args.workdir / f"{rom.replace('/', '_').replace(chr(92), '_')}-{case}"

    logs = [folder(rom, case) / "run.log" for rom, _ in groups for case in runner.CASES]
    before = digest(logs)
    args.out.mkdir(parents=True, exist_ok=True)
    report, summary, bad = [], [], 0
    for rom, expect in groups:
        names = runner.symbols(args, rom)[3]
        judged = argparse.Namespace(expect=expect)
        totals, holds, made = collections.Counter(), collections.Counter(), collections.Counter()
        for case in runner.CASES:
            log = folder(rom, case) / "run.log"
            variant = case.split("-")[1]
            seen = runner.parse(log)
            problems, detail = (runner.verdict(judged, case, log, names) if log.exists()
                                else (["no log"], ""))
            finished = log.exists() and runner.completion_problem(seen) is None
            if finished and variant.isdigit() and not seen["held"]:
                result = "UNREACHED"
            else:
                result = "FAIL" if problems else "PASS"
            totals[result] += 1
            report.append(f"{case:<20} {rom} {expect}  {detail}  {result}"
                          f"{': ' + '; '.join(problems) if problems else ''}")
            if result != "PASS":
                summary.append(report[-1])
                continue
            kind = "fade" if case.startswith("fade") else "battle"
            for row in seen["held"]:
                lock = {runner.ID_NUMBER: "free", runner.ID_NUMBER + 1: "taken"}.get(runner.number(row[5], 16), row[5])
                holds[f"{kind} lock={lock} {state(seen)}"] += 1
            rows, problem = controls(args, rom, expect, case, log)
            made["logs damaged"] += 1
            made["unchanged copies"] += rows.count("unchanged")
            for label in rows:
                if label == "unchanged":
                    continue
                added = label in checker.COMPLETION or (kind == "battle" and label not in checker.OUTPUT)
                group = ("player and order" if label in checker.PLAYER_AND_ORDER
                         else "added" if added else "earlier")
                made[f"{group} damaged copies"] += 1
                made[f"{kind} {label}"] += 1
            if kind == "battle" and state(seen) != "silent":
                made["stuck battle logs damaged"] += 1
            if problem:
                made["UNEXPECTED"] += 1
                summary.append(f"{case} {rom}: unexpected control verdict: {problem}")
        bad += totals["FAIL"] + totals["UNREACHED"] + made["UNEXPECTED"]
        summary.append(f"== {rom} (expect {expect}): {totals['PASS']} passed, {totals['FAIL']} failed, "
                       f"{totals['UNREACHED']} unreached, of {len(runner.CASES)}")
        summary.append(f"   holds: {dict(sorted(holds.items()))}")
        summary.append(f"   controls: {dict(sorted(made.items()))}")
    unchanged = digest(logs) == before
    summary.append(f"{len(before)} of {len(logs)} logs found; unchanged by replay: {unchanged}")
    (args.out / "verdicts.txt").write_text("\n".join(report) + "\n")
    (args.out / "summary.txt").write_text("\n".join(summary) + "\n")
    print("\n".join(summary))
    sys.exit(1 if bad or not unchanged else 0)


if __name__ == "__main__":
    main()
