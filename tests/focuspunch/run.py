#!/usr/bin/env python3
"""Cancelled Focus Punch in double battles: retail FireRed 1.1 against EarthBrown.

Build the retail control and EarthBrown first:
    make compare_firered_rev1
    make earthbrown

The second control is EarthBrown from before the fix: the same revision built
without the change in HandleTurnActionSelectionState. Keep its pokeearthbrown
.gba and .elf in build/focuspunch-test/prefix, or pass --prefix-dir.
--stock-dir and --fixed-dir name the folders holding the other two ROMs and
their .elf files; both default to the repository root.

--mgba must be a private portable copy of mGBA 0.11.0, by default
build/focuspunch-test/mgba/mGBA.exe: this script rewrites the qt.ini beside it.

Each ROM starts a new game with no save file, so no existing save is read or
written, then plays every scenario from one savestate. The fixture is described
in focus_punch_test.lua. It and stub.s use scratch EWRAM, and a run stops if a
build's linked data reaches it.

Retail keeps the left Pokemon's move after the right one presses B. If the left
one then switches or uses an item, the old move still counts: Focus Punch
charges, and Rage stays active. Retail 1.1 and the pre-fix build are expected to
show both. The fixed build must not, and must otherwise match retail 1.1.
"link-cancel-switch" handles B with the link flag set and must keep the retail
behavior on every build.
"""
import argparse
import hashlib
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
sys.path.insert(0, str(HERE.parent / "roamer"))
from run import autorun_entry, tool  # noqa: E402

# Functions whose chance rolls the script decides.
ROLLS = """BattleAI_SetupAIData Cmd_critcalc Cmd_adjustnormaldamage Cmd_accuracycheck
Cmd_seteffectwithchance""".split()
SITES = ROLLS + ["HandleTurnActionSelectionState"]
MENUS = ["HandleInputChooseTarget", "HandleInputChooseMove", "HandleInputChooseAction"]
SYMBOLS = SITES + """CB2_Overworld BattleMainCB2 gMain gPlayerParty gBattleMons gBattleTypeFlags
gBattlerControllerFuncs gDisplayedStringBattle gRngValue gBattlerAttacker gChosenActionByBattler
gChosenMoveByBattler gBattleCommunication gBattleControllerExecFlags gBattleBufferB gPartyMenu
gMultiUsePlayerCursor gTrainers gTrainerBattleOpponent_A SetActionsAndBattlersTurnOrder
BtlController_EmitEndBounceEffect BattleScriptExecute BattleScript_FocusPunchSetUp Random ZeroPlayerPartyMons
ScriptGiveMon SetMonMoveSlot FlagSet AddBagItem CheckBagHasItem StartTrainerBattle""".split()
STUB_GMAIN = 0x030030F0  # gMain's address as written into stub.s
# Scratch EWRAM the fixture writes. The addresses are read from the Lua script;
# the sizes follow its mailbox layout and two-Pokemon trainer party.
MAILBOX_SIZE, PARTY_SIZE = 0x30, 0x20
EWRAM_END = 0x02040000

# Each build and the name of its ROM. Retail 1.1 comes first: the others are
# compared with it.
BUILDS = {"stock11": "pokefirered_rev1", "prefix": "pokeearthbrown", "fixed": "pokeearthbrown"}
WORK = REPO / "build" / "focuspunch-test"

INVERSE = pow(1103515245, -1, 1 << 32)  # undoes ISO_RANDOMIZE1's multiplier
USE_MOVE, USE_ITEM, SWITCH = 0, 1, 2
NONE, RAGE, SPLASH, FOCUS_PUNCH = 0, 99, 150, 264
RATTATA, MACHAMP, SNORLAX = 19, 68, 143
LINK_FLAG = 2
MENU = ("hp0", "hp1", "hp2", "hp3", "species0", "species2", "attack", "rage", "items")

# What each scenario must show in the turn under test. A pair is (retail, fixed).
#   action, move   battler 0's action and remembered move as the turn is ordered
#   setups         battlers whose Focus Punch setup runs
#   cancelled      the move battler 0 chose before B was pressed
#   left, right    species in battlers 0 and 2 afterwards
#   hit            the foe battler that loses HP
CASES = {
    "success": dict(action=USE_MOVE, move=FOCUS_PUNCH, setups=[0], hit=1),
    "interrupted": dict(action=USE_MOVE, move=FOCUS_PUNCH, setups=[0], text="lost its focus"),
    "partner-switch": dict(action=USE_MOVE, move=FOCUS_PUNCH, setups=[0], right=RATTATA, hit=1),
    "switch": dict(action=SWITCH, move=NONE, setups=[], left=RATTATA),
    "item": dict(action=USE_ITEM, move=NONE, setups=[], item=True),
    "plain-cancel": dict(action=SWITCH, move=(SPLASH, NONE), setups=[], cancelled=SPLASH, left=RATTATA),
    "cancel-switch": dict(action=SWITCH, move=(FOCUS_PUNCH, NONE), setups=([0], []), cancelled=FOCUS_PUNCH,
                          left=RATTATA),
    "cancel-item": dict(action=USE_ITEM, move=(FOCUS_PUNCH, NONE), setups=([0], []), cancelled=FOCUS_PUNCH,
                        item=True),
    "cancel-move": dict(action=USE_MOVE, move=SPLASH, setups=[], cancelled=FOCUS_PUNCH),
    "cancel-refocus": dict(action=USE_MOVE, move=FOCUS_PUNCH, setups=[0], cancelled=FOCUS_PUNCH, hit=1),
    "cancel-partner-punch": dict(action=SWITCH, move=(FOCUS_PUNCH, NONE), setups=([0, 2], [2]),
                                 cancelled=FOCUS_PUNCH, left=RATTATA, hit=3),
    "rage-item": dict(action=USE_ITEM, move=NONE, setups=[], item=True, rage=0),
    "rage-cancel-item": dict(action=USE_ITEM, move=(RAGE, NONE), setups=[], cancelled=RAGE, item=True, rage=(1, 0)),
    "link-cancel-switch": dict(action=SWITCH, move=FOCUS_PUNCH, setups=[0], cancelled=FOCUS_PUNCH, left=RATTATA),
}
# Where the fix changes what the player sees, and the message it removes.
CHANGED = {"cancel-switch": "MACHAMP is tightening", "cancel-item": "MACHAMP is tightening",
           "cancel-partner-punch": "MACHAMP is tightening", "rage-cancel-item": "RAGE is building"}
NAMES = {0: "MACHAMP is tightening", 2: "SNORLAX is tightening"}


def symbols(args, elf):
    """Addresses the script needs, and every ROM function for bounding callers."""
    text = subprocess.run([tool(args, "nm"), "-n", str(elf)], check=True, capture_output=True, text=True).stdout
    found, starts = {}, []
    for parts in (line.split() for line in text.splitlines()):
        if len(parts) == 3:
            found.setdefault(parts[2], []).append(int(parts[0], 16))
            if parts[1] in "tT" and parts[0].startswith("08"):
                starts.append(int(parts[0], 16))
    missing = set(SYMBOLS + MENUS) - set(found)
    if missing:
        sys.exit(f"{elf} is missing symbols: {sorted(missing)}")
    table = {name: found[name][0] for name in SYMBOLS if len(found[name]) == 1}
    # Several controllers define the input handlers; the player's three sit together.
    anchor = max(found["HandleInputChooseTarget"])
    for name in MENUS:
        table[name] = min(found[name], key=lambda a: abs(a - anchor))
    duplicated = [name for name in SYMBOLS if name not in table]
    if duplicated:
        sys.exit(f"{elf} has more than one of: {duplicated}")
    if table["gMain"] != STUB_GMAIN:
        sys.exit(f"{elf}: gMain is not at the address stub.s uses")
    sites = {name: (table[name], min(a for a in starts if a > table[name])) for name in SITES}
    return table, sites


def build_stub(args, work):
    obj, binary = work / "stub.o", work / "stub.bin"
    subprocess.run([tool(args, "as"), "-mcpu=arm7tdmi", "-mthumb", str(HERE / "stub.s"), "-o", str(obj)], check=True)
    subprocess.run([tool(args, "objcopy"), "-O", "binary", "-j", ".text", str(obj), str(binary)], check=True)
    return binary.read_bytes()


def check_scratch(args, elf, stub):
    """Stop unless the fixture's EWRAM is clear of linked data and itself."""
    script = (HERE / "focus_punch_test.lua").read_text()
    declared = re.search(r"^local MAILBOX, STUB, PARTY = (\w+), (\w+), (\w+)$", script, re.M)
    mailbox, code, party = (int(value, 16) for value in declared.groups())
    if mailbox.to_bytes(4, "little") not in stub:
        sys.exit(f"stub.s does not use the mailbox at {mailbox:#010x} that the script writes")
    text = subprocess.run([tool(args, "objdump"), "-h", str(elf)], check=True, capture_output=True, text=True).stdout
    # Columns: index, name, size, address. Every section loaded into EWRAM counts.
    end = max(int(p[3], 16) + int(p[2], 16) for p in (line.split() for line in text.splitlines())
              if len(p) > 3 and p[0].isdigit() and p[3].startswith("02"))
    previous = "linked data"
    for start, size, what in sorted([(mailbox, MAILBOX_SIZE, "mailbox"), (code, len(stub), "stub"),
                                     (party, PARTY_SIZE, "trainer party")]):
        if start < end:
            sys.exit(f"{elf}: the {what} at {start:#010x} overlaps the {previous}, which ends at {end:#010x}")
        previous, end = what, start + size
    if end > EWRAM_END:
        sys.exit(f"{elf}: the {previous} runs past the end of EWRAM")


def parse(log):
    """Per scenario: the turns (from "order" records), menus and cancel records."""
    result, current = {}, None
    status = {}
    if not log.exists():
        return result, status
    for line in log.read_text(errors="replace").splitlines():
        kind, *fields = line.split("|")
        if kind in ("started", "done", "error"):
            status[kind] = "|".join(fields)
        elif kind == "scenario":
            current = result[fields[0]] = {"turns": [], "menus": [], "msgs": []}
        elif current is None:
            continue
        elif kind == "msg":
            # The move menu builds names, PP and type in the same buffer, and which
            # of them a frame catches depends on timing. Only battle text has
            # lower case letters.
            if any(c.islower() for c in fields[0]):
                current["msgs"].append(fields[0])
                if current["turns"]:
                    current["turns"][-1]["msgs"].append(fields[0])
        elif kind == "order":
            current["turns"].append({"order": [int(v) for v in fields], "setups": [], "msgs": []})
        elif kind == "setup":
            current["turns"][-1]["setups"].append(int(fields[0]))
        elif kind == "menu":
            current["menus"].append(dict(zip(MENU, map(int, fields))))
        elif kind == "precancel":
            current["precancel"] = int(fields[0])
        elif kind == "cancel":
            current["cancel"] = (int(fields[0]), int(fields[1]))
        elif kind == "continued":
            current["continued"] = True
    return result, status


def judge(label, name, seen):
    fixed = label == "fixed"
    case = CASES[name]

    def expect(key, default=None):
        value = case.get(key, default)
        return value[fixed] if isinstance(value, tuple) else value

    rage_first = name.startswith("rage")
    turns = 3 if rage_first else 2
    if "continued" not in seen or len(seen["turns"]) != turns or len(seen["menus"]) != turns + 1:
        return [f"did not finish: {len(seen['turns'])} turns, {len(seen['menus'])} menus"], ""
    test, extra = seen["turns"][-2], seen["turns"][-1]
    before, after = seen["menus"][-3], seen["menus"][-2]
    problems = []

    def check(what, got, wanted):
        if got != wanted:
            problems.append(f"{what} {got}, wanted {wanted}")

    action, _, move, _ = test["order"]
    check("battler 0 action", action, expect("action"))
    check("battler 0 remembered move", move, expect("move"))
    check("setups", test["setups"], expect("setups"))
    for battler, text in NAMES.items():
        shown = sum(text in message for message in test["msgs"])
        check(f"'{text}' messages", shown, int(battler in expect("setups")))
    if "cancelled" in case:
        link = name.startswith("link")
        kept = not fixed or link
        check("move as B was pressed", seen.get("precancel"), case["cancelled"])
        check("move after B and link flag", seen.get("cancel"),
              (case["cancelled"] if kept else NONE, LINK_FLAG if link else 0))
    else:
        check("unexpected cancel", seen.get("cancel"), None)
    check("battler 0 species", after["species0"], expect("left", MACHAMP))
    check("battler 2 species", after["species2"], expect("right", SNORLAX))
    withdrew = [i for i, message in enumerate(test["msgs"]) if "ome back" in message]
    check("withdrawals", len(withdrew), int(RATTATA in (after["species0"], after["species2"])))
    if withdrew and expect("setups") and name.endswith("cancel-switch"):
        tightened = [i for i, message in enumerate(test["msgs"]) if NAMES[0] in message]
        if not tightened or tightened[0] > withdrew[0]:
            problems.append(f"Focus was not tightened before the withdrawal: {test['msgs']}")

    check("X Attacks left", after["items"], 0 if expect("item") else 1)
    gain = after["attack"] - before["attack"]
    building = sum("RAGE is building" in message for message in test["msgs"])
    check("RAGE is building messages", building, int(expect("rage") == 1))
    check("Attack stages gained", gain, int(bool(expect("item"))) + int(expect("rage") == 1))
    if "rage" in case:
        check("RAGE active after the turn", after["rage"], expect("rage"))

    lost = [before[f"hp{b}"] - after[f"hp{b}"] for b in range(4)]
    for foe in (1, 3):
        if (lost[foe] > 0) != (expect("hit") == foe):
            problems.append(f"foe battler {foe} lost {lost[foe]} HP")
    if "text" in case and not any(case["text"] in message for message in test["msgs"]):
        problems.append(f"missing '{case['text']}': {test['msgs']}")
    check("setups in the extra turn", extra["setups"], [])

    detail = (f"action={action} move={move} setups={test['setups']} hp_lost={lost} "
              f"species={after['species0']},{after['species2']} attack+{gain} rage={after['rage']}")
    return problems, detail


def compare(label, name, seen, stock):
    """Against retail 1.1: identical, except for the lines the fix removes."""
    if not stock or "continued" not in stock or "continued" not in seen:
        return ["no retail 1.1 result to compare with"]
    wanted, got = stock["msgs"], seen["msgs"]
    if label == "fixed" and name in CHANGED:
        if name == "rage-cancel-item":
            # Without the extra Attack stage, later state may differ; compare up to it.
            cut = next((i for i, m in enumerate(wanted) if CHANGED[name] in m), 0)
            wanted, got = wanted[:cut], got[:cut]
        else:
            wanted = [m for m in wanted if CHANGED[name] not in m]
    problems = []
    if got != wanted:
        problems.append(f"messages differ from retail 1.1: {got} vs {wanted}")
    if not (label == "fixed" and name == "rage-cancel-item") and seen["menus"] != stock["menus"]:
        problems.append(f"battle state differs from retail 1.1: {seen['menus']} vs {stock['menus']}")
    return problems


def collect(label, log):
    """A run's scenario records, and why the run itself failed (None if it did not).

    Records can look complete in a run that errored or was cut off, so this is
    judged apart from the scenarios.
    """
    seen, status = parse(log)
    if "error" in status:
        reason = f"script error: {status['error'] or '(no message)'}"
    elif "done" not in status:
        reason = "script did not finish (no done marker)" if "started" in status else "script never ran"
    else:
        return seen, None
    failure = f"{label}: {reason} (see {log})"
    print(f"FAIL: {failure}", flush=True)
    return seen, failure


def run(args, work, label, rom, stub):
    if not Path(args.mgba).is_file():
        sys.exit(f"{args.mgba} is missing; copy a portable mGBA folder there or pass --mgba")
    table, sites = symbols(args, rom.with_suffix(".elf"))
    check_scratch(args, rom.with_suffix(".elf"), stub)
    folder = work / f"run-{label}"
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir()
    path = Path(shutil.copy(rom.with_suffix(".gba"), folder))
    print(f"{label}: {rom}.gba sha1 {hashlib.sha1(path.read_bytes()).hexdigest()}", flush=True)
    log, script = folder / "run.log", folder / "autorun.lua"
    cfg = (f"local CFG = {{log=[[{log}]], dir=[[{folder.as_posix()}]], inverse={INVERSE}, "
           f"stub={{{','.join(map(str, stub))}}}, "
           f"sym={{{','.join(f'{k}={v}' for k, v in table.items())}}}, "
           f"sites={{{','.join(f'{k}={{{a},{b}}}' for k, (a, b) in sites.items())}}}, "
           f"scenarios={{{','.join(repr(s) for s in args.scenarios)}}}}}\n")
    script.write_text(cfg + (HERE / "focus_punch_test.lua").read_text())
    settings = Path(args.mgba).parent / "qt.ini"
    saved = settings.read_bytes() if settings.exists() else None
    try:
        settings.write_text(autorun_entry(script))
        command = [args.mgba]
        for option in ("videoSync=0", "audioSync=0", "mute=1", "fpsTarget=600"):
            command += ["-C", option]
        process = subprocess.Popen(command + [str(path)])
        try:
            deadline = time.time() + args.timeout
            while time.time() < deadline and process.poll() is None and "done" not in parse(log)[1]:
                time.sleep(1)
        finally:
            if process.poll() is None:
                process.kill()  # only the mGBA process started here
                process.wait()
    finally:
        if saved is None:
            settings.unlink(missing_ok=True)
        else:
            settings.write_bytes(saved)
    return collect(label, log)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--mgba", default=str(WORK / "mgba" / "mGBA.exe"))
    parser.add_argument("--msys", default=r"C:\msys64")
    parser.add_argument("--workdir", default=str(WORK),
                        help="must be outside %%TEMP%%, or mGBA stops on a warning dialog")
    parser.add_argument("--stock-dir", default=str(REPO))
    parser.add_argument("--prefix-dir", default=str(WORK / "prefix"))
    parser.add_argument("--fixed-dir", default=str(REPO))
    parser.add_argument("--builds", nargs="+", default=list(BUILDS), choices=list(BUILDS))
    parser.add_argument("--scenarios", nargs="+", default=list(CASES), choices=list(CASES))
    parser.add_argument("--timeout", type=int, default=900, help="seconds per mGBA run")
    args = parser.parse_args()

    work = Path(args.workdir).resolve()
    work.mkdir(parents=True, exist_ok=True)
    stub = build_stub(args, work)
    folders = {"stock11": args.stock_dir, "prefix": args.prefix_dir, "fixed": args.fixed_dir}
    failed, total = 0, 0
    broken = []  # runs that errored or did not finish
    stock = {}
    for label in (b for b in BUILDS if b in args.builds):
        rom = Path(folders[label]).resolve() / BUILDS[label]
        if not Path(f"{rom}.gba").exists():
            print(f"{label}: {rom}.gba is missing")
            failed, total = failed + 1, total + 1
            continue
        results, failure = run(args, work, label, rom, stub)
        if failure:
            broken.append(failure)
        if label == "stock11":
            stock = results
        for name in args.scenarios:
            seen = results.get(name)
            if seen is None:
                problems, detail = ["not run"], ""
            else:
                problems, detail = judge(label, name, seen)
                if label != "stock11" and "stock11" in args.builds:
                    problems += compare(label, name, seen, stock.get(name))
            total += 1
            failed += bool(problems)
            verdict = "FAIL: " + "; ".join(problems) if problems else "PASS"
            print(f"{label:<7} {name:<20} {detail}  {verdict}", flush=True)
    print(f"{total - failed}/{total} passed")
    if broken:
        print(f"{len(broken)} run(s) failed:", *broken, sep="\n  ")
    sys.exit(1 if failed or broken else 0)


if __name__ == "__main__":
    main()
