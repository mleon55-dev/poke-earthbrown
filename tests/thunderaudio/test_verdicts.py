#!/usr/bin/env python3
"""Offline checks of run.py's rules on synthetic logs and bytes. No ROM, ELF or emulator.

    python -B tests/thunderaudio/test_verdicts.py -v
"""
import argparse
import contextlib
import importlib.util
import io
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

HERE = Path(__file__).resolve().parent


def load(name):
    spec = importlib.util.spec_from_file_location(f"thunderaudio_{name}", HERE / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


runner, checker, replay = load("run"), load("check_verdicts"), load("replay")
GMAIN = runner.STUB_GMAIN


def battle_log(expect, case="thunder-1"):
    """A passing log of thunder-1 or thunder-natural under the given expectation."""
    held = case == "thunder-1"
    stuck = held and expect == "stuck"
    lock = runner.ID_NUMBER + (expect == "clean")
    lines = ["started|1", f"imm|1|1|10|SE1|0|08000000|{int(held)}"]
    if held:
        lines += [f"held|1|1|10|SE1|0|{lock:08x}|100", "resumed|1|101"]
    else:
        lines += ["imm|1|2|11|SE1|1|08000000|0"]
    lines += ["snap|menu1|0|0|0|0|1|0", "snap|menu2|0|0|0|0|1|0", "outcome|1", "snap|field|0|0|0|0|1|0",
              "field|1", "bgm|100", "se|1|1"]
    if stuck:
        lines += ["chan|silenced|0|130|255|64|64|00000000|1|00000000", "snap|silenced|1|1|0|0|1|0", "pcm|47"]
    else:
        lines += ["snap|silenced|0|0|0|0|1|0", "pcm|0"]
    return "\n".join(lines + ["done|1"]) + "\n"


SONGS = {0x08000001: "mus_route3", 0x08000002: "mus_lavender"}


def fade_log(expect):
    """A passing log of fadein-1 under the given expectation."""
    stuck = expect == "stuck"
    lines = ["started|1"]
    for crossing, song in enumerate(SONGS, 1):
        held = crossing == 1
        lines += [f"fadein|{crossing}|300|8|1", f"imm|{crossing}|1|10|BGM|0|08000000|{int(held)}"]
        if held:
            lines += [f"held|1|1|10|BGM|0|{runner.ID_NUMBER + (not stuck):08x}|100", "resumed|1|101"]
        lines += [f"snap|crossing{crossing}|0|0|0|0|1|0",
                  f"faded|{crossing}|{song:08x}|00000001|0|256|50|{runner.ID_NUMBER:08x}|64,64|30"]
    lines += ["field|1", "bgm|100", "se|1|1"]
    if stuck:
        lines += ["chan|silenced|0|130|255|64|64|00000000|1|00000000", "snap|silenced|1|1|0|0|1|0", "pcm|47"]
    else:
        lines += ["snap|silenced|0|0|0|0|1|0", "pcm|0"]
    return "\n".join(lines + ["done|1"]) + "\n"


class Folder(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)

    def problems(self, expect, case, text, names={}):
        """The verdict run.py and replay.py use, and the one the controls use."""
        log = self.folder / "run.log"
        log.write_text(text)
        live = runner.verdict(argparse.Namespace(expect=expect), case, log, names)[0]
        judged = runner.judge(expect, case, runner.parse(log), names)[0]
        return live, judged


class Completion(Folder):
    def test_only_one_done_and_no_error_finishes(self):
        text = battle_log("clean")
        self.assertEqual(self.problems("clean", "thunder-1", text), ([], []))
        for label, damaged, reason in checker.completion_variants(text):
            with self.subTest(label):
                for problems in self.problems("clean", "thunder-1", damaged):
                    self.assertEqual(len(problems), 1)
                    self.assertIn(reason, problems[0])

    def test_parsing_keeps_repeats(self):
        log = self.folder / "run.log"
        log.write_text("error|one\ndone|1\nerror|two\ndone|1\n")
        seen = runner.parse(log)
        self.assertEqual((seen["done"], seen["error"]), (["1", "1"], ["one", "two"]))


class BattleHolds(Folder):
    def test_every_damaged_copy_fails_for_its_reason(self):
        for expect in ("stuck", "clean"):
            for case in ("thunder-1", "thunder-natural"):
                text = battle_log(expect, case)
                self.assertEqual(self.problems(expect, case, text), ([], []), (expect, case))
                for label, damaged, reason in checker.battle_variants(text, expect, case.split("-")[1]):
                    with self.subTest(expect=expect, case=case, label=label):
                        for problems in self.problems(expect, case, damaged):
                            self.assertTrue(any(reason in problem for problem in problems), problems)

    def test_a_hold_on_the_music_player_fails_only_for_its_player(self):
        text = battle_log("clean")
        for player in ("SE1", "SE2"):
            with self.subTest(player=player):
                self.assertEqual(self.problems("clean", "thunder-1", text.replace("SE1", player)), ([], []))
        for problems in self.problems("clean", "thunder-1", text.replace("SE1", "BGM")):
            self.assertEqual(problems, ["the hold was on the BGM player, not SE1 or SE2"])

    def test_a_resume_before_its_hold_fails_only_for_its_order(self):
        for case, text, names in (("thunder-1", battle_log("clean"), {}), ("fadein-1", fade_log("clean"), SONGS)):
            with self.subTest(case):
                self.assertEqual(self.problems("clean", case, text, names), ([], []))
                early = dict((row[0], row[1]) for row in checker.wrong_records(text, "clean", "1"))["resume-early"]
                self.assertEqual(sorted(early.splitlines()), sorted(text.splitlines()))
                for problems in self.problems("clean", case, early, names):
                    self.assertEqual(problems, ["the resume was recorded before its hold"])

    def test_every_damaged_fade_copy_fails_for_its_reason(self):
        for expect in ("stuck", "clean"):
            text = fade_log(expect)
            self.assertEqual(self.problems(expect, "fadein-1", text, SONGS), ([], []), expect)
            for label, damaged, reason in checker.fade_variants(text, expect, "1"):
                with self.subTest(expect=expect, label=label):
                    for problems in self.problems(expect, "fadein-1", damaged, SONGS):
                        self.assertTrue(any(reason in problem for problem in problems), problems)

    def test_an_off_case_may_not_be_held(self):
        text = battle_log("clean", "thunder-natural")
        self.assertEqual(self.problems("clean", "thunder-off", text), ([], []))
        live = self.problems("clean", "thunder-off", "resumed|1|101\n" + text)[0]
        self.assertIn("the unheld case was held", live[0])


class Relocation(unittest.TestCase):
    GMAIN_HERE = 0x03001234

    def stub(self, *words):
        return b"\x30\xb5" + b"".join(struct.pack("<I", word) for word in words) + b"\x00\x47"

    def test_relocates_from_the_audited_and_the_earlier_mailbox(self):
        for mailbox in (0x0203FD80, 0x0203FC00):
            with self.subTest(mailbox=hex(mailbox)):
                self.assertEqual(runner.relocate_stub(self.stub(mailbox, GMAIN), self.GMAIN_HERE),
                                 self.stub(runner.MAILBOX, self.GMAIN_HERE))

    def test_rejects_a_missing_or_repeated_literal(self):
        for words in ((GMAIN,), (0x0203FF00, GMAIN), (0x0203FD80, 0x0203FD80, GMAIN),
                      (0x0203FD80, 0x0203FC00, GMAIN), (0x0203FD80,), (0x0203FD80, GMAIN, GMAIN)):
            with self.subTest(words=[hex(word) for word in words]), self.assertRaises(ValueError):
                runner.relocate_stub(self.stub(*words), self.GMAIN_HERE)


class Suite(Folder):
    CASES = ["thunder-natural", "thunder-1"]

    def replay(self, held_log, real_controls=False):
        """The exit status and summary of a replay whose other case passes.

        The negative controls are left out unless real_controls.
        """
        for case, text in zip(self.CASES, (battle_log("clean", "thunder-natural"), held_log)):
            (self.folder / f"rom-{case}").mkdir(exist_ok=True)
            (self.folder / f"rom-{case}" / "run.log").write_text(text)
        argv = ["replay.py", "--clean", "rom", "--workdir", str(self.folder), "--out", str(self.folder / "out")]
        output = io.StringIO()
        controls = replay.controls if real_controls else lambda *ignored: ([], None)
        with mock.patch.object(replay.runner, "CASES", self.CASES), mock.patch.object(sys, "argv", argv), \
                mock.patch.object(replay.runner, "symbols", lambda args, rom: (None, None, None, {})), \
                mock.patch.object(replay, "controls", controls), \
                contextlib.redirect_stdout(output), self.assertRaises(SystemExit) as stopped:
            replay.main()
        return stopped.exception.code, output.getvalue()

    def test_a_checker_that_reports_normally_passes(self):
        code, summary = self.replay(battle_log("clean"), real_controls=True)
        self.assertEqual(code, 0, summary)
        self.assertNotIn("unexpected control verdict", summary)
        self.assertIn("'player and order damaged copies': 2", summary)

    def rewritten(self, rewrite):
        """A replay whose thunder-1 report is the real one with its lines rewritten."""
        run = subprocess.run

        def checker_run(command, **options):
            done = run(command, **options)
            if command[command.index("--case") + 1] == "thunder-1":
                lines = done.stdout.splitlines()
                rewrite(lines)
                done.stdout = "\n".join(lines) + "\n"
            return done

        with mock.patch.object(replay.subprocess, "run", checker_run):
            return self.replay(battle_log("clean"), real_controls=True)

    def test_a_complete_report_passes(self):
        report = []
        code, summary = self.rewritten(report.extend)
        self.assertEqual(code, 0, summary)
        footer = f"0 {checker.FINISHED}"
        self.assertEqual((report.count(footer), report[-1]), (1, footer))
        labels = [line.split()[0] for line in report[:-1]]
        expected = [label for label, _, _ in checker.copies("thunder-1", "clean", battle_log("clean"))]
        self.assertEqual(labels, expected)

    def test_an_incomplete_or_wrong_report_fails_the_suite(self):
        # Line 0 is the unchanged copy, 1 and 2 are damaged ones, the last is the footer.
        # The footer rewrites keep every verdict, so only the footer rule can object.
        first, second = [label for label, _, _ in checker.copies("thunder-1", "clean", battle_log("clean"))[1:3]]

        def replace(index, old, new):
            def rewrite(lines):
                self.assertIn(old, lines[index])
                lines[index] = lines[index].replace(old, new)
            return rewrite

        def only_unchanged(lines):
            del lines[1:-1]

        def drop(lines):
            del lines[1]

        def repeat(lines):
            lines[1] = lines[2]

        def extra(lines):
            lines.insert(1, "made_up_2       FAIL: boom")

        for name, rewrite, wanted in (
                ("one row", only_unchanged, f"missing verdicts: {first}, {second}, "),
                ("missing", drop, f"missing verdicts: {first}"),
                ("duplicate", repeat, f"missing verdicts: {first}; duplicate verdicts: {second}"),
                ("unknown", extra, "unknown verdicts: made_up_2"),
                ("unknown instead", replace(1, first, "made-up"), f"missing verdicts: {first}; unknown verdicts: made-up"),
                ("damaged passes", lambda lines: lines.__setitem__(1, f"{first:<16} PASS"), f"wrong verdicts: {first}"),
                ("unchanged fails", replace(0, "PASS", "FAIL: boom"), "wrong verdicts: unchanged"),
                ("unexpected", lambda lines: lines.__setitem__(1, lines[1] + "  <- UNEXPECTED"), f"wrong verdicts: {first}"),
                ("no footer", lambda lines: lines.pop(), "no successful footer"),
                ("footer first", lambda lines: lines.insert(0, lines.pop()), "misplaced successful footer"),
                ("footer between", lambda lines: lines.insert(2, lines.pop()), "misplaced successful footer"),
                ("footer twice", lambda lines: lines.append(lines[-1]), "duplicate successful footer")):
            with self.subTest(name):
                code, summary = self.rewritten(rewrite)
                self.assertEqual(code, 1, summary)
                self.assertIn("thunder-1 rom: unexpected control verdict: the checker exited 0 ", summary)
                self.assertIn(wanted, summary)
                self.assertNotIn("thunder-natural rom: unexpected", summary)

    def test_a_silent_or_unfinished_checker_fails_the_suite(self):
        run = subprocess.run
        # Exit status and output: nothing at all, or verdicts that stop short of the end.
        for code, stdout in ((0, ""), (2, ""), (0, "unchanged        PASS\n")):
            def checker_run(command, **options):
                if command[command.index("--case") + 1] != "thunder-1":
                    return run(command, **options)
                return subprocess.CompletedProcess(command, code, stdout, "")

            with self.subTest(code=code, stdout=stdout), mock.patch.object(replay.subprocess, "run", checker_run):
                status, summary = self.replay(battle_log("clean"), real_controls=True)
                self.assertEqual(status, 1, summary)
                self.assertIn(f"thunder-1 rom: unexpected control verdict: the checker exited {code} ", summary)
                self.assertNotIn("thunder-natural rom: unexpected", summary)

    def test_deleted_hold_evidence_fails_the_suite(self):
        text = battle_log("clean")
        code, summary = self.replay(text)
        self.assertEqual(code, 0, summary)
        deleted = "".join(line for line in text.splitlines(True) if not line.startswith(("held|", "resumed|")))
        code, summary = self.replay(deleted)
        self.assertEqual(code, 1, summary)
        self.assertIn("1 passed, 0 failed, 1 unreached", summary)


if __name__ == "__main__":
    unittest.main()
