"""Replay each archived preflight with the current tests/scratch.py. Reads only.

    python -B tests/ewram_audit/recheck.py

INVENTORY below states what the archive holds: each log, its exit status and the
suite/ROM checks in it. It is written out here, not gathered from logs/, so that
evidence which has gone missing is noticed.

What a `scratch:` line has to say never comes from the log. The buffer sizes and
the ranges a script does not declare are read from the source of the suite's
runner, the addresses from its Lua fixture, the stub's size from the archived
stub and the mailbox's from tests/scratch.py. Each logged range list must be that
one, and checking the same fixture, ROM, ELF and stub again must print the same
line. Each ROM and ELF the job ran needs exactly one matching SHA-1 record.
recheck_controls.py shows that incomplete and altered archives fail.
"""

import ast
import contextlib
import functools
import hashlib
import io
import operator
import os
import re
import sys
from collections import Counter
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
ARTIFACTS = Path(os.environ.get("EARTHBROWN_EWRAM_ARTIFACTS", REPO)).resolve()
ARCHIVE = Path(os.environ.get("EARTHBROWN_EWRAM_ARCHIVE", ARTIFACTS / "build/ewram-audit")).resolve()
sys.dont_write_bytecode = True
sys.path.insert(0, str(REPO / "tests"))
import scratch  # noqa: E402

# The Lua sources each runner joins, where it is not the one script in its folder.
SOURCES = {
    "eeveeevo": ["clock/clock_test.lua", "eeveeevo/eevee_test.lua"],
    "lighting": ["clock/clock_test.lua", "lighting/lighting_test.lua", "lighting/race_test.lua"],
    "movehistoryai": ["weatherai/weather_ai_test.lua"],
    "tradeevo": ["dojohint/dojo_hint_test.lua", "tradeevo/trade_evo_test.lua"],
}
STOCK, EB, LG = "pokefirered_rev1", "pokeearthbrown", "pokeleafgreen_rev1"
EGGPRE = "build/eggspeed/pre/pokeearthbrown"


def pre(suite):
    return f"build/{suite}-test/prefix/pokeearthbrown"


def three(suite, older=None):
    return [STOCK, older or pre(suite), EB]


def cave(older):
    return ["pokefirered", STOCK, EB, f"build/alteringcave-test/{older}/pokeearthbrown"]


def job(suite, roms, status=0, hashed=None):
    """One log: its suite, the ROM of each of its checks, its exit status, the ROMs hashed."""
    return suite, roms, status, hashed or sorted(set(roms))


def copies(*names):
    return [f"build/ewram-audit/runs/tradeevo/rom/{name}/rom" for name in names]


# Exit status 1 is a recorded outcome: the known and expected failures, and the
# alteringcave run against the wrong comparison ROM.
INVENTORY = {
    "abilitycure": job("abilitycure", three("abilitycure"), 1),
    "alteringcave": job("alteringcave", cave("prechange-4e27eccfa")),
    "alteringcave-wrong-prechange": job("alteringcave", cave("prechange"), 1),
    "celadonmetlocation": job("celadonmetlocation", three("celadon", "build/celadon-prefix/pokeearthbrown")),
    "clock": job("clock", [STOCK, EB, EB, "build/clock-linkfix/preclock/pokeearthbrown"]),
    "daycarefence": job("daycarefence", three("daycarefence")),
    "disobedience": job("disobedience", three("disobedience")),
    "dojohint": job("dojohint", [EB]),
    "eeveeevo": job("eeveeevo", [STOCK, EB, EB, "build/eevee-test/prechange/pokeearthbrown"]),
    "eggspeed-firered": job("eggspeed", [STOCK]),
    "eggspeed-fixed": job("eggspeed", [EB]),
    "eggspeed-leafgreen": job("eggspeed", [LG]),
    "eggspeed-pre-bonus": job("eggspeed", [EGGPRE], 1),
    "eggspeed-pre-stock": job("eggspeed", [EGGPRE]),
    "encountermerge": job("encountermerge", [STOCK, EB]),
    "eventtickets": job("eventtickets", [STOCK, EB, "build/eventtickets-test/off/pokeearthbrown"]),
    "evolearn": job("evolearn", three("evolearn"), 1),
    "facade": job("facade", three("facade")),
    "fishingarea": job("fishingarea", three("fishingarea"), 1),
    "focuspunch": job("focuspunch", three("focuspunch")),
    "foresight": job("foresight", three("foresight")),
    "fossilreward": job("fossilreward", [STOCK, EB, "build/fossilreward-prechange/pokeearthbrown"]),
    "icefall": job("icefall", three("icefall")),
    "lighting": job("lighting", [EB]),
    "lightningrod": job("lightningrod", three("lightningrod")),
    "mail": job("mail", [STOCK, EB]),
    "movedetails": job("movedetails", three("movedetails", "build/movedetails-prefix/pokeearthbrown")),
    "movehistoryai": job("movehistoryai",
                         three("movehistoryai", "build/movehistoryai-test/matched/prefix/pokeearthbrown")),
    "multistrike": job("multistrike", three("multistrike"), 1),
    "partyswap": job("partyswap", three("partyswap"), 1),
    "pcwindow": job("pcwindow", [STOCK, EB]),
    "roamer": job("roamer", [STOCK, EB]),
    "softboiled": job("softboiled", three("softboiled", "build/softboiled-test/prefix-roms/pokeearthbrown")),
    "spdef": job("spdef", three("spdef")),
    "starterresearch": job("starterresearch", [STOCK, EB]),
    # This runner checks copies of its ROMs and logs the hashes of the originals.
    "tradeevo": job("tradeevo", copies("stock", "earthbrown", "prefix"),
                    hashed=[STOCK, EB, "build/nina-prefix/pokeearthbrown"]),
    "weatherai": job("weatherai", three("weatherai")),
}
# Totals the table above must add up to: logs, suite/ROM checks, suites, ROM and ELF files, nonzero exits.
TOTALS = (37, 96, 32, 60, 7)

LINE = re.compile(r"^scratch: (\w+): (.+?\.gba): (.*); linked EWRAM ends (0x[0-9a-f]+)$", re.M)
RANGE = re.compile(r"(\w+) (0x[0-9a-f]+)-(0x[0-9a-f]+)")
SHA1 = re.compile(r"^sha1[ \t]+(\S+)[ \t]+(.*?)[ \t]*$", re.M)
OPERATORS = {ast.Add: operator.add, ast.Sub: operator.sub, ast.Mult: operator.mul}


def source(suite):
    names = SOURCES.get(suite) or [f"{suite}/{next((REPO / 'tests' / suite).glob('*_test.lua')).name}"]
    parts = [(REPO / "tests" / name).read_text(encoding="utf-8") for name in names]
    if suite == "tradeevo":
        parts[0] = parts[0].partition("-- Dojo\n")[0]
    return "\n".join(parts)


def value(node, constants):
    """A runner's constant expression. Anything else is an error, never a guess."""
    if isinstance(node, ast.Constant):
        return node.value
    if isinstance(node, ast.Name) and node.id in constants:
        return constants[node.id]
    if isinstance(node, ast.BinOp) and type(node.op) in OPERATORS:
        return OPERATORS[type(node.op)](value(node.left, constants), value(node.right, constants))
    if isinstance(node, ast.Dict) and None not in node.keys:
        return {value(k, constants): value(v, constants) for k, v in zip(node.keys, node.values)}
    if isinstance(node, (ast.List, ast.Tuple)):
        return [value(item, constants) for item in node.elts]
    raise ValueError(f"line {node.lineno}: `{ast.unparse(node)}` is not a constant")


@functools.lru_cache(maxsize=None)
def runner_call(suite):
    """(sizes, extra) that the suite's runner gives scratch.preflight(), from its source."""
    tree = ast.parse((REPO / "tests" / suite / "run.py").read_text(encoding="utf-8"))
    constants = {}
    for node in tree.body:
        if isinstance(node, ast.Assign) and len(node.targets) == 1 and isinstance(node.targets[0], ast.Name):
            with contextlib.suppress(ValueError, TypeError):  # not a size
                constants[node.targets[0].id] = value(node.value, constants)
    calls = [node for node in ast.walk(tree)
             if isinstance(node, ast.Call) and ast.unparse(node.func) == "scratch.preflight"]
    if len(calls) != 1:
        raise ValueError(f"{len(calls)} calls of scratch.preflight(), expected 1")
    arguments = dict(zip(("suite", "roms", "script", "stub", "sizes", "extra"), calls[0].args))
    arguments.update({keyword.arg: keyword.value for keyword in calls[0].keywords})
    if "stub" not in arguments or value(arguments["suite"], constants) != suite:
        raise ValueError(f"scratch.preflight() is not called for {suite} with a stub")
    sizes = value(arguments["sizes"], constants) if "sizes" in arguments else {}
    extra = value(arguments["extra"], constants) if "extra" in arguments else []
    return sizes, [tuple(item) for item in extra]


def span(start, size):
    return f"{scratch.span(start, size)} ({size} byte(s))"


def range_problems(where, text, expected):
    """How the range list of one `scratch:` line differs from the expected one."""
    logged = {}
    for name, first, last in RANGE.findall(text):
        logged.setdefault(name, []).append((int(first, 16), int(last, 16) - int(first, 16) + 1))
    wanted = {name: (start, size) for name, start, size in expected}
    problems = []
    for name, want in wanted.items():
        found = logged.get(name, [])
        if not found:
            problems.append(f"{where}: missing range {name} {scratch.span(*want)}")
        if len(found) > 1:
            problems.append(f"{where}: {len(found)} copies of range {name}")
        for other in sorted(set(found) - {want}):
            problems.append(f"{where}: range {name} is {span(*other)}, expected {span(*want)}")
    for name in logged.keys() - wanted.keys():
        problems += [f"{where}: unexpected range {name} {scratch.span(*found)}" for found in logged[name]]
    return problems


@functools.lru_cache(maxsize=None)
def artifact(name):
    prefix = "build/ewram-audit/"
    if name.startswith(prefix):
        return ARCHIVE / name[len(prefix):]
    return ARTIFACTS / name


@functools.lru_cache(maxsize=None)
def sha1(name):
    return hashlib.sha1(artifact(name).read_bytes()).hexdigest()


def relative(path):
    """Resolve the recorded path to its inventory name across checkout locations."""
    name = str(path).replace("\\", "/")
    if name.endswith(".gba"):
        name = name[:-4]
    candidates = {rom for _, roms, _, _ in INVENTORY.values() for rom in roms}
    for candidate in sorted(candidates, key=len, reverse=True):
        if name == candidate or name.endswith("/" + candidate):
            return candidate
    return name


def load_logs():
    return {p.stem: p.read_text(encoding="utf-8", errors="replace") for p in (ARCHIVE / "logs").glob("*.log")}


def replay(name, text, problems):
    """Check one log against its INVENTORY entry. Returns what was confirmed."""
    suite, roms, status, hashed = INVENTORY[name]
    confirmed, checked, matched = 0, set(), False

    found = [int(code) for code in re.findall(r"^exit (\d+) after", text, re.M)]
    if not found:
        problems.append(f"{name}: missing exit-status record (expected exit {status})")
    elif found != [status]:
        problems.append(f"{name}: exit-status records {found}, expected [{status}]")
    else:
        matched = True

    records = SHA1.findall(text)
    expected = {f"{rom}.{extension}" for rom in hashed for extension in ("gba", "elf")}
    for path in sorted(expected - {path for _, path in records}):
        problems.append(f"{name}: missing SHA-1 record for {path}")
    for path in sorted({path for _, path in records} - expected):
        problems.append(f"{name}: unexpected SHA-1 record for {path}")
    digests = {}
    for digest, path in records:
        digests.setdefault(path, []).append(digest)
    for path in sorted(expected & digests.keys()):
        if len(digests[path]) > 1:
            kind = "identical" if len(set(digests[path])) == 1 else "conflicting"
            problems.append(f"{name}: {len(digests[path])} {kind} SHA-1 records for {path}, expected 1")
            continue
        digest = digests[path][0]
        try:
            if sha1(path) != digest:
                problems.append(f"{name}: {path} is not the file that was run")
            else:
                checked.add(path)
        except OSError as error:
            problems.append(f"{name}: cannot read {path}: {error.strerror}")

    lines = list(LINE.finditer(text))
    logged = Counter((line[1], relative(line[2])) for line in lines)
    wanted = Counter((suite, rom) for rom in roms)
    for (which, rom), count in sorted((wanted - logged).items()):
        problems.append(f"{name}: missing {count} suite/ROM check(s): {which} on {rom}")
    for (which, rom), count in sorted((logged - wanted).items()):
        problems.append(f"{name}: {count} unexpected suite/ROM check(s): {which} on {rom}")

    stubs = {p.read_bytes() for p in (ARCHIVE / "runs" / name).rglob("stub.bin")}
    if len(stubs) != 1:
        problems.append(f"{name}: {len(stubs)} different archived stubs, expected 1")
        return confirmed, checked, matched
    stub = stubs.pop()
    script = source(suite)
    try:
        sizes, extra = runner_call(suite)
        declared = dict(sizes, MAILBOX=scratch.MAILBOX_SIZE, STUB=len(stub))
        expected_ranges = scratch.declared(script, declared) + extra
    except (OSError, SyntaxError, TypeError, ValueError) as error:
        problems.append(f"{name}: no expected ranges for {suite}: {error}")
        return confirmed, checked, matched
    for line in lines:
        key = line[1], relative(line[2])
        wrong = range_problems(f"{name}: {key[0]} on {key[1]}", line[3], expected_ranges) if key[0] == suite else []
        problems += wrong
        if not wanted[key]:
            continue
        wanted[key] -= 1  # a repeated line counts no more often than it is expected
        if wrong:
            continue
        out = io.StringIO()
        try:
            with contextlib.redirect_stdout(out):
                scratch.preflight(suite, [artifact(key[1])], script, stub, sizes, extra)
        except SystemExit as error:
            problems.append(f"{name}: {error.code}")
            continue
        actual = out.getvalue().strip().replace(str(artifact(key[1])) + ".gba", line[2], 1)
        if actual != line[0]:
            problems.append(f"{name}: now {actual!r}, was {line[0]!r}")
            continue
        confirmed += 1
    return confirmed, checked, matched


def main(logs=None):
    """Replay logs, {name: text}, by default those in logs/. Returns the exit code."""
    logs = load_logs() if logs is None else logs
    problems, files, suites, checks, exits, nonzero = [], set(), set(), 0, 0, []

    folders = {p.parent.name for p in (REPO / "tests").glob("*/run.py")
               if "scratch.preflight(" in p.read_text(encoding="utf-8")}
    listed = {suite for suite, _, _, _ in INVENTORY.values()}
    totals = (len(INVENTORY), sum(len(roms) for _, roms, _, _ in INVENTORY.values()), len(listed),
              2 * len({rom for _, _, _, hashed in INVENTORY.values() for rom in hashed}),
              sum(status != 0 for _, _, status, _ in INVENTORY.values()))
    if totals != TOTALS:
        problems.append(f"the inventory adds up to {totals}, not {TOTALS}")
    if folders != listed:
        problems.append(f"runners calling the guard and inventory suites differ: {sorted(folders ^ listed)}")

    for name in sorted(set(logs) - set(INVENTORY)):
        problems.append(f"{name}: log is not in the inventory")
    for name, (suite, roms, status, _) in INVENTORY.items():
        if name not in logs:
            problems.append(f"{name}: missing log ({len(roms)} {suite} suite/ROM checks and exit status {status})")
            continue
        confirmed, checked, matched = replay(name, logs[name], problems)
        checks += confirmed
        files |= checked
        if confirmed == len(roms):
            suites.add(suite)
        if matched:
            exits += 1
            nonzero += [name] if status else []
    # A suite with several logs counts only if all of them were confirmed.
    suites -= {INVENTORY[p.split(":")[0]][0] for p in problems if p.split(":")[0] in INVENTORY}

    print(f"{len(suites)}/{totals[2]} suites, {checks}/{totals[1]} suite/ROM checks replayed")
    print(f"{len(files)}/{totals[3]} ROM/ELF files match their logged SHA-1")
    print(f"{exits}/{totals[0]} exit statuses as recorded; nonzero: {nonzero}")
    for problem in problems:
        print("PROBLEM", problem)
    print(len(problems), "problems")
    return int(bool(problems))


if __name__ == "__main__":
    sys.exit(main())
