"""Controls for recheck.py: incomplete archives must fail. Changes nothing on disk.

    python -B tests/ewram_audit/recheck_controls.py

Each control edits an in-memory copy of the logs and requires exit code 1 and a
diagnostic naming what is missing.
"""

import contextlib
import io
import re
import sys

sys.dont_write_bytecode = True
import recheck  # noqa: E402

ORIGINAL = recheck.load_logs()


def without(name, pattern):
    """The logs with the first line of one log that matches pattern removed."""
    text, count = re.subn(pattern + r".*\n", "", ORIGINAL[name], count=1, flags=re.M)
    assert count == 1, (name, pattern)
    return {**ORIGINAL, name: text}


def duplicated_check(name):
    """One check of a log replaced by a second copy of another of its checks."""
    first, second = [m[0] for m in recheck.LINE.finditer(ORIGINAL[name])][:2]
    return {**ORIGINAL, name: ORIGINAL[name].replace(second, first)}


def edited(name, old, new):
    """The logs with the first occurrence of old in one log changed to new."""
    assert old in ORIGINAL[name], (name, old)
    return {**ORIGINAL, name: ORIGINAL[name].replace(old, new, 1)}


def sha1_line(name, path):
    """The one SHA-1 line a log holds for path, newline included."""
    lines = re.findall(rf"^sha1 [0-9a-f]{{40}} {re.escape(path)}\n", ORIGINAL[name], re.M)
    assert len(lines) == 1, (name, path)
    return lines[0]


def controls():
    dojohint_missing = {name: text for name, text in ORIGINAL.items() if name != "dojohint"}
    yield "empty archive", {}, [f"{name}: missing log" for name in recheck.INVENTORY]
    yield "missing suite log", dojohint_missing, ["dojohint: missing log"]
    yield ("missing ROM check", without("focuspunch", r"^scratch: focuspunch: .*pokefirered_rev1\.gba"),
           ["focuspunch: missing 1 suite/ROM check(s): focuspunch on pokefirered_rev1"])
    yield ("missing exit status", without("roamer", r"^exit \d"),
           ["roamer: missing exit-status record"])
    yield ("missing exit status of a known failure", without("evolearn", r"^exit \d"),
           ["evolearn: missing exit-status record (expected exit 1)"])
    yield ("missing SHA-1 record", without("mail", r"^sha1 [0-9a-f]{40} pokeearthbrown\.elf"),
           ["mail: missing SHA-1 record for pokeearthbrown.elf"])
    yield ("duplicated check in place of another", duplicated_check("focuspunch"),
           ["focuspunch: missing 1 suite/ROM check(s)", "focuspunch: 1 unexpected suite/ROM check(s)"])
    yield ("duplicated log in place of another", {**ORIGINAL, "dojohint": ORIGINAL["mail"]},
           ["dojohint: missing 1 suite/ROM check(s): dojohint on pokeearthbrown"])
    yield ("extra copy of a log", {**dojohint_missing, "mail-copy": ORIGINAL["mail"]},
           ["dojohint: missing log", "mail-copy: log is not in the inventory"])
    markers = "MARKERS 0x0203fe00-0x0203ffdf"
    yield ("shortened range", edited("alteringcave", markers, "MARKERS 0x0203fe00-0x0203fe00"),
           ["alteringcave: alteringcave on pokeearthbrown: range MARKERS is 0x0203fe00-0x0203fe00 (1 byte(s)), "
            "expected 0x0203fe00-0x0203ffdf (480 byte(s))"])
    yield ("missing runner-supplied range", edited("lighting", ", CONTROL 0x0203fe00-0x0203fe07", ""),
           ["lighting: lighting on pokeearthbrown: missing range CONTROL 0x0203fe00-0x0203fe07"])
    yield ("extra range", edited("lighting", "; linked EWRAM", ", SPARE 0x0203ff00-0x0203ff03; linked EWRAM"),
           ["lighting: lighting on pokeearthbrown: unexpected range SPARE 0x0203ff00-0x0203ff03"])
    yield ("duplicate range", edited("alteringcave", markers, f"{markers}, {markers}"),
           ["alteringcave: alteringcave on pokeearthbrown: 2 copies of range MARKERS"])
    line = sha1_line("mail", "pokeearthbrown.elf")
    yield ("identical duplicate SHA-1 record", edited("mail", line, line + line),
           ["mail: 2 identical SHA-1 records for pokeearthbrown.elf, expected 1"])
    other = f"sha1 {'0' * 40} pokeearthbrown.elf\n"
    yield ("conflicting duplicate SHA-1 record", edited("mail", line, line + other),
           ["mail: 2 conflicting SHA-1 records for pokeearthbrown.elf, expected 1"])
    yield ("known failure recorded as success",
           {**ORIGINAL, "fishingarea": re.sub(r"^exit 1 ", "exit 0 ", ORIGINAL["fishingarea"], flags=re.M)},
           ["fishingarea: exit-status records [0], expected [1]"])


def run(logs):
    with contextlib.redirect_stdout(io.StringIO()) as out:
        code = recheck.main(logs)
    return code, out.getvalue()


def main():
    code, out = run(ORIGINAL)
    print(f"{'ok  ' if code == 0 else 'FAIL'} unchanged copy passes: exit {code}")
    failed = int(code != 0)
    for label, logs, expected in controls():
        code, out = run(logs)
        missing = [text for text in expected if f"PROBLEM {text}" not in out]
        good = code == 1 and not missing
        failed += not good
        lines = out.strip().splitlines()
        print(f"{'ok  ' if good else 'FAIL'} {label}: exit {code}, {lines[-1]}")
        print("      " + next((line for line in lines if line.startswith("PROBLEM")), "no problem reported"))
        print(f"      {lines[0]}; {lines[2].split(';')[0]}")
        for text in missing:
            print("      not reported:", text)
    print(f"{failed} controls failed")
    return int(failed > 0)


if __name__ == "__main__":
    sys.exit(main())
