#!/usr/bin/env python3
"""Regression controls for chain.py's replay verdicts and archive checks.

Every control runs the real `chain.py --rejudge` command on a scratch copy of a
finished run and must exit nonzero with the diagnostic for the fault it planted.
No mGBA, no build; the given run folder and binaries are only read.

  python -B tests/audiochain/test_verdicts.py --workdir <finished chain.py folder> \\
      --out <new folder> --roms stock=... prefix=... thunder=... combined=...

A log control changes a run.log and records the changed hash in the scratch
manifest, so the archive check passes and the verdict rule has to reject it. An
archive control leaves the manifest as recorded, unless the fault is in the
manifest itself.
"""
import argparse
import hashlib
import json
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
LABELS = ("stock", "prefix", "thunder", "combined")
PLAYERS = {"thunder": ("SE1", "SE2"), "thunderbolt": ("SE2", "SE1")}  # move: (right, wrong)


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def tree(folder):
    return {path.relative_to(folder).as_posix(): digest(path) for path in folder.rglob("*") if path.is_file()}


def late_start(lines):
    return [lines[1], lines[0], *lines[2:]]


def early_finish(lines):
    return [lines[0], lines[-1], *lines[1:-1]]


def trailing_record(lines):
    return [*lines, "final|snap|late|0|0"]


def repeated_start(lines):
    return [lines[0], lines[0], *lines[1:]]


def unknown_record(lines):
    return [*lines[:-1], "final|unknown|1", lines[-1]]


def interleaved_step(lines):
    """A thunder record moved behind every later step; first appearances stay in order."""
    walk = next(line for line in lines if line.startswith("thunder|walk|"))
    rest = [line for line in lines if line != walk]
    return [*rest[:-1], walk, rest[-1]]


def extra_marker(kind):
    """A second marker inside the thunder block; the genuine first and last records stay."""
    def change(lines):
        index = next(i for i, line in enumerate(lines) if line.startswith("thunder|"))
        return [*lines[:index + 1], f"thunder|{kind}|1", *lines[index + 1:]]

    return change


def wrong_player(move):
    """The hold and its injected track clear both moved to the other player."""
    right, wrong = PLAYERS[move]

    def change(lines):
        out, changed = [], 0
        for line in lines:
            fields = line.split("|")
            if fields[:2] == [move, "held"] or (fields[:2] == [move, "imm"] and fields[-1] == "1"):
                assert fields[5] == right, line
                fields[5] = wrong
                changed += 1
            out.append("|".join(fields))
        assert changed == 2, changed
        return out

    return change


LOG_CONTROLS = [
    ("late-start", late_start, ["first record is"]),
    ("early-finish", early_finish, ["last record is"]),
    ("trailing-record", trailing_record, ["last record is"]),
    ("repeated-start", repeated_start, ["wanted exactly one setup|started|1"]),
    ("extra-start", extra_marker("started"),
     ["misplaced started marker in step thunder: 'thunder|started|1', only step setup may record it"]),
    ("extra-finish", extra_marker("done"),
     ["misplaced done marker in step thunder: 'thunder|done|1', only step all may record it"]),
    ("unknown-record", unknown_record, ["malformed log records"]),
    ("interleaved-step", interleaved_step, ["not contiguous blocks in the declared order"]),
    ("wrong-player-thunder", wrong_player("thunder"),
     ["thunder: held record is on SE2, wanted SE1", "thunder: injected track-clear record is on SE2, wanted SE1"]),
    ("wrong-player-thunderbolt", wrong_player("thunderbolt"),
     ["thunderbolt: held record is on SE1, wanted SE2",
      "thunderbolt: injected track-clear record is on SE1, wanted SE2"]),
]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--workdir", required=True, type=Path, help="a finished chain.py run with all four builds")
    parser.add_argument("--out", required=True, type=Path, help="new folder for the scratch copies and outputs")
    parser.add_argument("--roms", nargs="+", required=True, help="label=path without extension")
    args = parser.parse_args()
    roms = dict(spec.split("=", 1) for spec in args.roms)
    if set(roms) != set(LABELS):
        parser.error(f"--roms needs exactly {', '.join(LABELS)}")
    source, out = args.workdir.resolve(), args.out.resolve()
    if out.exists() and any(out.iterdir()):
        sys.exit(f"refusing populated output folder {out}")
    out.mkdir(parents=True, exist_ok=True)

    stems = {}  # scratch copies of the binaries, so a control can remove or change one
    for label, name in roms.items():
        original = (REPO / name).resolve()
        stems[label] = out / "roms" / label / original.name
        stems[label].parent.mkdir(parents=True)
        for suffix in (".gba", ".elf"):
            shutil.copy2(f"{original}{suffix}", f"{stems[label]}{suffix}")

    def scratch_run(name, labels):
        work = out / "cases" / name / "work"
        work.mkdir(parents=True)
        shutil.copy2(source / "manifest.json", work)
        for label in labels:
            (work / label).mkdir()
            for path in [source / label / "run.log", *sorted((source / label).glob("*.png"))]:
                shutil.copy2(path, work / label)
        return work

    results = []

    def rejudge(name, work, labels, wanted, binaries=None):
        """wanted: {label: [diagnostic, ...]} for a control, or None for a run that must pass."""
        binaries = binaries or stems
        command = [sys.executable, "-B", str(HERE / "chain.py"), "--rejudge", "--workdir", str(work),
                   "--roms", *(f"{label}={binaries[label]}" for label in labels)]
        before = tree(work)
        done = subprocess.run(command, cwd=REPO, capture_output=True, text=True, errors="replace")
        text = done.stdout + done.stderr
        (work.parent / "output.txt").write_text(text)
        problems = []
        if tree(work) != before:
            problems.append("the replay changed its work folder")
        if "Traceback" in text:
            problems.append("traceback")
        if wanted is None:
            if done.returncode:
                problems.append(f"exit {done.returncode}, wanted 0")
        else:
            if not done.returncode:
                problems.append("exit 0")
            for label, diagnostics in wanted.items():
                failures = [line for line in done.stdout.splitlines() if line.startswith(f"{label}: FAIL")]
                problems += [f"{label}: no diagnostic {text!r}" for text in diagnostics
                             if not any(text in line for line in failures)]
        shown = next((line for line in done.stdout.splitlines() if ": FAIL" in line), "")
        results.append({"control": name, "exit": done.returncode, "problems": problems, "diagnostic": shown})
        verdict = "NOT OK: " + "; ".join(problems) if problems else "ok"
        print(f"{name}: exit {done.returncode}, {verdict}")
        if shown and not problems:
            print(f"    {shown.replace(str(out), '<out>')[:230]}")

    rejudge("unchanged-copy", scratch_run("unchanged-copy", LABELS), LABELS, None)

    for label in LABELS:
        for control, change, diagnostics in LOG_CONTROLS:
            name = f"{label}-{control}"
            work = scratch_run(name, [label])
            log = work / label / "run.log"
            lines = log.read_text().splitlines()
            changed = change(lines)
            assert changed != lines, name
            log.write_text("\n".join(changed) + "\n")
            manifest = json.loads((work / "manifest.json").read_text())
            manifest["files"][f"{label}/run.log"] = digest(log)
            (work / "manifest.json").write_text(json.dumps(manifest, indent=1))
            rejudge(name, work, [label], {label: diagnostics})

    # Stock and pre-port expect the same behavior, so only their hashes tell them apart.
    work = scratch_run("swapped-logs", ["stock", "prefix"])
    (work / "stock" / "run.log").write_bytes((source / "prefix" / "run.log").read_bytes())
    (work / "prefix" / "run.log").write_bytes((source / "stock" / "run.log").read_bytes())
    rejudge("swapped-logs", work, ["stock", "prefix"],
            {"stock": ["stock/run.log: sha256"], "prefix": ["prefix/run.log: sha256"]})
    rejudge("swapped-roms", scratch_run("swapped-roms", ["stock", "prefix"]), ["stock", "prefix"],
            {"stock": ["roms.stock.gba_sha256", "roms.stock.elf_sha256"],
             "prefix": ["roms.prefix.gba_sha256", "roms.prefix.elf_sha256"]},
            binaries={"stock": stems["prefix"], "prefix": stems["stock"]})

    for label in LABELS:
        for suffix in ("gba", "elf"):
            binary = Path(f"{stems[label]}.{suffix}")
            kept = binary.read_bytes()
            for fault, message in (("missing", "file is missing"), ("changed", "sha256")):
                name = f"{label}-{fault}-{suffix}"
                work = scratch_run(name, [label])
                if fault == "missing":
                    binary.unlink()
                else:
                    binary.write_bytes(kept + b"\0")
                try:
                    rejudge(name, work, [label], {label: [f".{suffix}: {message}"]})
                finally:
                    binary.write_bytes(kept)

        shot = f"{label}/thunder-menu1.png"

        def archive(fault, edit, diagnostics):
            name = f"{label}-{fault}"
            work = scratch_run(name, [label])
            edit(work)
            rejudge(name, work, [label], {label: diagnostics})

        def change_log(work):
            log = work / label / "run.log"
            log.write_bytes(log.read_bytes() + b" ")

        def change_shot(work):
            path = work / shot
            path.write_bytes(path.read_bytes() + b"\0")

        def add_shot(work):
            shutil.copy2(work / shot, work / label / "extra.png")

        def forget_shot(work):
            (work / shot).unlink()
            manifest = json.loads((work / "manifest.json").read_text())
            del manifest["files"][shot]
            (work / "manifest.json").write_text(json.dumps(manifest, indent=1))

        archive("changed-log", change_log, [f"{label}/run.log: sha256"])
        archive("missing-log", lambda work: (work / label / "run.log").unlink(),
                [f"{label}/run.log: file is missing"])
        archive("changed-screenshot", change_shot, [f"{shot}: sha256"])
        archive("missing-screenshot", lambda work: (work / shot).unlink(), [f"{shot}: file is missing"])
        archive("added-screenshot", add_shot, [f"{label}/extra.png: not in the manifest"])
        archive("dropped-screenshot-record", forget_shot, [f"manifest has no record of {shot}"])

    work = scratch_run("missing-manifest", ["stock"])
    (work / "manifest.json").unlink()
    rejudge("missing-manifest", work, ["stock"], {"stock": ["manifest.json"]})

    shutil.rmtree(out / "roms")
    (out / "results.json").write_text(json.dumps(results, indent=1))
    bad = [row["control"] for row in results if row["problems"]]
    print(f"\n{len(results) - 1} controls and 1 unchanged copy, {len(bad)} not as required")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
