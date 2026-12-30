#!/usr/bin/env python3
"""The suite must fail when a run errored, did not finish or lost the link guard.

    test_run_status.py --workdir RUNS [--roms ROMS]

Replays the three logs run.py left under RUNS through its main(), without mGBA,
and writes nothing there. RUNS is the --workdir of the run to judge, and has no
default so that an older set of logs is never picked up by accident. ROMS holds
the stock11, prefix and fixed folders of ROMs, by default
build/focuspunch-test; main() only checks that they exist.

Each negative control changes a copy of one log in memory. The run-status
controls leave every scenario record as it was. The link-guard controls change
the fixed build's link-flag record only.
"""
import argparse
import contextlib
import importlib.util
import io
import sys
import unittest
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True
# The runner imports tests/roamer/run.py as "run", so load it under another name.
spec = importlib.util.spec_from_file_location("focuspunch_run", Path(__file__).resolve().with_name("run.py"))
suite = importlib.util.module_from_spec(spec)
spec.loader.exec_module(suite)

WORK = None  # the run being replayed, set from --workdir
ROMS = suite.WORK  # the folder holding stock11, prefix and fixed, set from --roms

LINK_RECORD = "cancel|264|2"  # Focus Punch still remembered, link flag set


class MemoryLog:
    """What parse() needs from a log path, with the text held in memory."""

    def __init__(self, path, text):
        self.path, self.text = path, text

    def exists(self):
        return True

    def read_text(self, **_):
        return self.text

    def __str__(self):
        return str(self.path)


def archived(label):
    path = WORK / f"run-{label}" / "run.log"
    return MemoryLog(path, path.read_text(errors="replace"))


def replay(changed=None):
    """main() on all three logs; "changed" replaces the log of one build."""
    changed = changed or {}

    def fake_run(args, work, label, rom, stub):
        return suite.collect(label, changed.get(label) or archived(label))

    argv = ["run.py", "--workdir", str(WORK), "--stock-dir", str(ROMS / "stock11"),
            "--prefix-dir", str(ROMS / "prefix"), "--fixed-dir", str(ROMS / "fixed")]
    out = io.StringIO()
    with mock.patch.object(suite, "run", fake_run), mock.patch.object(suite, "build_stub", lambda *_: []), \
            mock.patch.object(sys, "argv", argv), contextlib.redirect_stdout(out):
        try:
            suite.main()
        except SystemExit as stop:
            return stop.code, out.getvalue().splitlines()
    raise AssertionError("main() returned without an exit code")


def verdicts(lines):
    """The scenario lines of a replay: one per build and scenario."""
    return [l for l in lines if l.split()[0] in suite.BUILDS and l.split()[1] in suite.CASES]


def without_done(text):
    return "".join(line for line in text.splitlines(True) if not line.startswith("done|"))


def with_error(text):
    return text.replace("done|", "error|injected failure\ndone|")


class RunStatus(unittest.TestCase):
    def test_archived_logs_pass(self):
        code, lines = replay()
        for label in suite.BUILDS:
            passed = [l for l in verdicts(lines) if l.split()[0] == label and l.endswith("PASS")]
            print(f"{label}: {len(passed)}/{len(suite.CASES)}")
            self.assertEqual(len(passed), len(suite.CASES))
        self.assertEqual((code, lines[-1]), (0, "42/42 passed"))

    def control(self, change, reason):
        clean = verdicts(replay()[1])
        self.assertEqual(len(clean), 42)
        for label in suite.BUILDS:
            with self.subTest(build=label):
                original = archived(label)
                altered = MemoryLog(original.path, change(original.text))
                self.assertNotEqual(altered.text, original.text)
                self.assertEqual(suite.parse(altered)[0], suite.parse(original)[0])
                code, lines = replay({label: altered})
                diagnostic = f"{label}: {reason} (see {original.path})"
                print(f"{label}: exit {code}, {reason}")
                self.assertEqual(code, 1)
                self.assertIn(f"FAIL: {diagnostic}", lines)
                self.assertEqual(verdicts(lines), clean)  # no scenario verdict changed
                self.assertIn("42/42 passed", lines)
                self.assertEqual(lines[-2:], ["1 run(s) failed:", f"  {diagnostic}"])

    def test_missing_done_fails(self):
        self.control(without_done, "script did not finish (no done marker)")

    def test_error_with_done_fails(self):
        self.control(with_error, "script error: injected failure")

    def link_control(self, record, got):
        clean = verdicts(replay()[1])
        original = archived("fixed")
        records = original.text.split("\n")
        self.assertEqual(records.count(LINK_RECORD), 1)
        records[records.index(LINK_RECORD)] = record
        code, lines = replay({"fixed": MemoryLog(original.path, "\n".join(records))})
        changed = [new for old, new in zip(clean, verdicts(lines)) if old != new]
        diagnostic = f"move after B and link flag {got}, wanted (264, 2)"
        print(f"{record}: exit {code}, {diagnostic}")
        self.assertEqual(code, 1)
        self.assertEqual(len(verdicts(lines)), 42)
        self.assertEqual(len(changed), 1)
        self.assertEqual(changed[0].split()[:2], ["fixed", "link-cancel-switch"])
        self.assertTrue(changed[0].endswith(f"  FAIL: {diagnostic}"), changed[0])
        self.assertEqual(lines[-1], "41/42 passed")  # and no run-status failure

    def test_link_guard_cleared_move_fails(self):
        self.link_control("cancel|0|2", (0, 2))

    def test_link_guard_missing_flag_fails(self):
        self.link_control("cancel|264|0", (264, 0))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--workdir", required=True, help="the --workdir of the run to replay")
    parser.add_argument("--roms", default=str(suite.WORK))
    args, rest = parser.parse_known_args()
    WORK, ROMS = Path(args.workdir).resolve(), Path(args.roms).resolve()
    unittest.main(argv=[sys.argv[0], *rest])
