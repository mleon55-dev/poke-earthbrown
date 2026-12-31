#!/usr/bin/env python3
"""Show that run.py's verdicts reject a passing log once it is damaged.

Takes the run.log of a case that passes, writes damaged copies into OUT and
judges each. The original is only read. No emulator is run.

    check_verdicts.py build/thunderaudio-test/.../run.log --case thunder-1 --out build/verdicts

Every log gets damaged completion records, and a battle log damaged hold
records. A held log gets its resume moved before its hold, and a held battle log
its hold moved to the music player. A battle log that ends silent also gets a
damaged PCM peak and orphans.

A fade case also needs the build it came from, for the song names in its .elf,
and that build's expectation:

    check_verdicts.py build/.../run.log --case fadein-3 --out build/verdicts
        --rom build/thunderaudio-roms/fixed/pokeearthbrown --expect clean
"""
import argparse
import importlib.util
import re
import sys
from pathlib import Path

spec = importlib.util.spec_from_file_location("thunderaudio_run", Path(__file__).with_name("run.py"))
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)

SNAP = re.compile(r"^snap\|silenced\|0\|0\|", re.M)
COMPLETION = ("done-missing", "done-zero", "done-twice", "error-then-done")
OUTPUT = ("pcm-removed", "pcm-nonzero", "pcm-invalid", "orphan-unlooped", "orphan-looped")
PLAYER_AND_ORDER = ("hold-bgm", "resume-early")
FINISHED = "unexpected verdict(s); original log unchanged"  # ends a complete report


def orphan(text, looped):
    """One orphaned channel in the final snapshot, with the peak left at zero."""
    text, count = SNAP.subn(f"snap|silenced|1|{looped}|", text)
    assert count == 1, "the log has no clean final snapshot"
    return text + f"chan|silenced|0|130|255|64|64|00000000|{looped}|00000000\n"


def change(text, pattern, replacement, count=1):
    """text with exactly count lines rewritten."""
    text, made = re.subn(pattern, replacement, text, flags=re.M)
    assert made == count, f"expected {count} line(s) matching {pattern}, found {made}"
    return text


def completion_variants(text):
    done = r"^done\|1\n"
    return [
        ("done-missing", change(text, done, ""), "did not finish"),
        ("done-zero", change(text, done, "done|0\n"), "exactly one done|1"),
        ("done-twice", change(text, done, "done|1\ndone|1\n"), "exactly one done|1"),
        ("error-then-done", change(text, done, "error|boom\ndone|1\n"), "reported an error"),
    ]


def wrong_records(text, expect, variant):
    """The held case's damage: the other build's lock, and a clear one past the real one."""
    lock = runner.ID_NUMBER + (0 if expect == "clean" else 1)
    other = str(int(variant) + 1)
    wrong_lock = change(text, r"^(held(?:\|\w+){5})\|[0-9a-f]{8}\|", rf"\g<1>|{lock:08x}|")
    wrong_clear = change(text, rf"^(held\|\d+\|){variant}\|", rf"\g<1>{other}|")
    wrong_clear = change(wrong_clear, rf"^resumed\|{variant}\|", f"resumed|{other}|")
    wrong_everywhere = change(wrong_clear, rf"^(imm\|\d+\|){variant}(\|.*\|1)$", rf"\g<1>{other}\2")
    stopped = change(text, r"^(resumed\|\d+)\|\d+$", r"\1|" + re.search(r"^held\|.*\|(\d+)$", text, re.M)[1])
    early = change(text, r"^(held\|.*\n)((?:.*\n)*?)(resumed\|.*\n)", r"\3\1\2")
    return [
        ("resume-early", early, "recorded before its hold"),
        ("lock-wrong", wrong_lock, "lock at the hold"),
        ("clear-wrong", wrong_clear, f"held at track clear {other}"),
        # The injected clear agrees too, so only the case's own number can object.
        ("clear-wrong-all", wrong_everywhere, f"held at track clear {other}"),
        ("hold-removed", change(text, r"^held\|.*\n", ""), "exactly one complete hold"),
        ("resume-removed", change(text, r"^resumed\|.*\n", ""), "exactly one resume"),
        ("resume-twice", change(text, r"^(resumed\|.*\n)", r"\1\1"), "exactly one resume"),
        ("counter-stopped", stopped, "did not advance"),
    ]


def battle_variants(text, expect, variant):
    variants = []
    if variant.isdigit():
        injected = r"^(imm\|.*)\|1$"
        second = change(change(text, r"^held\|1\|", "held|2|"), r"^imm\|1\|(.*\|1)$", r"imm|2|\1")
        # The injected clear moves too, so only the player itself can object.
        music = change(text, r"^(held(?:\|\d+){3})\|SE[12]\|", r"\1|BGM|")
        music = change(music, r"^(imm(?:\|\d+){3})\|SE[12](\|.*\|1)$", r"\1|BGM\2")
        variants += wrong_records(text, expect, variant) + [
            ("hold-bgm", music, "the hold was on the BGM player"),
            ("hold-twice", change(text, r"^(held\|.*\n)", r"\1\1"), "exactly one complete hold"),
            ("evidence-removed", change(text, r"^(held|resumed)\|.*\n", "", 2), "exactly one complete hold"),
            ("injection-removed", change(text, injected, r"\1|0"), "does not match the injected clear"),
            ("injection-twice", change(text, r"^(imm\|.*\|1\n)", r"\1\1"), "does not match the injected clear"),
            ("second-use", second, "held in use of the move 2"),
        ]
    else:
        held = f"held|1|1|222|SE1|0|{runner.ID_NUMBER:08x}|100\n"
        flagged, count = re.subn(r"^(imm\|.*)\|0$", r"\1|1", text, count=1, flags=re.M)
        assert count == 1, "the log has no cleared track to flag"
        variants += [
            ("hold-added", held + text, "the unheld case was held"),
            ("resume-added", "resumed|1|101\n" + text, "the unheld case was held"),
            ("injection-added", flagged, "the unheld case was held"),
        ]
    # Output damage means something only where the log ends silent.
    if SNAP.search(text) and re.search(r"^pcm\|0$", text, re.M):
        variants += [
            ("pcm-removed", change(text, r"^pcm\|0\n", ""), "no valid PCM peak"),
            ("pcm-nonzero", change(text, r"^pcm\|0$", "pcm|7"), "PCM peak 7"),
            ("pcm-invalid", change(text, r"^pcm\|0$", "pcm|"), "no valid PCM peak"),
            ("orphan-unlooped", orphan(text, 0), "orphaned channel"),
            ("orphan-looped", orphan(text, 1), "orphaned channel"),
        ]
    return variants


def fade_variants(text, expect, variant):
    mask = r"^(snap\|silenced(?:\|\d+){5})\|\d+$"
    variants = [
        ("mask-missing", change(text, mask, r"\1"), "no tone-generator mask"),
        ("mask-empty", change(text, mask, r"\1|"), "not a four-bit number"),
        ("mask-text", change(text, mask, r"\1|x"), "not a four-bit number"),
        ("mask-too-big", change(text, mask, r"\1|16"), "not a four-bit number"),
    ]
    if not variant.isdigit():
        record = f"held|1|1|222|BGM|0|{runner.ID_NUMBER:08x}|100\nresumed|1|101\n"
        return variants + [("hold-added", record + text, "the unheld case was held")]
    return variants + wrong_records(text, expect, variant)


def read_log(log):
    return log.read_bytes().decode().replace(chr(13), "")  # mGBA writes CRLF on Windows


def copies(case, expect, text):
    """Every copy a report must judge, as (label, text, reason it must fail for)."""
    variant = case.split("-")[1]
    damage = fade_variants if case.startswith("fade") else battle_variants
    return [("unchanged", text, None)] + damage(text, expect, variant) + completion_variants(text)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("log", type=Path)
    parser.add_argument("--case", required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--expect", choices=("stuck", "clean"), default="clean")
    parser.add_argument("--rom", help="path without extension, for a fade case's song names")
    parser.add_argument("--msys", default=r"C:\msys64")
    args = parser.parse_args()
    fade = args.case.startswith("fade")
    if fade and not args.rom:
        parser.error("a fade case needs --rom")

    names = runner.symbols(args, args.rom)[3] if fade else {}
    original = args.log.read_bytes()
    text = read_log(args.log)
    args.out.mkdir(parents=True, exist_ok=True)
    wrong = 0
    for label, damaged, reason in copies(args.case, args.expect, text):
        copy = args.out / f"{args.case}-{label}.log"
        copy.write_bytes(damaged.encode())
        problems, _ = runner.judge(args.expect, args.case, runner.parse(copy), names)
        # A damaged copy must fail, and for the reason it was damaged.
        ok = not problems if reason is None else any(reason in problem for problem in problems)
        wrong += not ok
        print(f"{label:<16} {'PASS' if not problems else 'FAIL: ' + '; '.join(problems)}"
              f"{'' if ok else '  <- UNEXPECTED'}")
    assert args.log.read_bytes() == original
    print(f"{wrong} {FINISHED}")
    sys.exit(1 if wrong else 0)


if __name__ == "__main__":
    main()
