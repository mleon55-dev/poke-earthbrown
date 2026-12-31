#!/usr/bin/env python3
"""Status-curing Ability on entry: stock FireRed 1.1 against EarthBrown.

Build both first (make compare_firered_rev1; make earthbrown). Each case starts a
new game with no save file, so no existing save is read or written, then fights
one scripted wild battle through the ordinary menus.

The check is made at the first moment the incoming Pokemon is active: the first
time after it enters that a move starts or the player is asked to act. That is
before any move can cure it through the ordinary end-of-move check.

EarthBrown must be cured there. Stock is the control and is expected to show the
delay. The "control-*" cases have an Ability that does not cure the status, and
the "link-*" cases flag the battle as a link battle while Pokemon enter; both must
match stock move for move, including every Random() call.

The RNG also advances every VBlank, so its raw value depends on how many frames
have passed. A build that runs a little longer can drop a frame where stock just
makes it. Each sample therefore has the VBlank advances taken off before it is
compared, which still catches any change to the RNG made by anything else. What
is taken off is checked too: in every ROM each run of VBlankIntr and of
VBlankCB_Battle must make exactly one Random() call, and the VBlank places that
call it must be the same as in stock. VBlankIntr is the only caller of
VBlankCB_Battle, so each VBlankIntr may hold at most one run of it. It makes its
own Random() call after that run returns, so that call shows the run is over, and
a run that begins after it in the same VBlankIntr is rejected as out of order. So
is a battle callback call logged after it in the VBlankIntr already under way when
counting started, which may have neither handler's entry. A log is judged only
if it has no "error" record and exactly one "done|1".
offline_controls.py shows, without mGBA, that these checks reject altered logs.

The "link-*" cases also check that EarthBrown's cure helpers leave
gBattlescriptCurrInstr alone while the battle is flagged. Stock and the build
from before the fix have no helpers, so there is nothing to check on them.

To run the build from before the fix, keep its .gba and .elf in a folder and
pass its path without extension. It is judged as EarthBrown, so it should fail:
    --roms pokefirered_rev1 build/abilitycure-test/prefix/pokeearthbrown pokeearthbrown
"""
import argparse
import bisect
import importlib.util
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.append(str(HERE.parent))
import scratch  # noqa: E402  (tests/scratch.py)
REPO = HERE.parents[1]
sys.path.insert(0, str(HERE.parent / "roamer"))
from run import autorun_entry, build_stub, tool  # noqa: E402

_spec = importlib.util.spec_from_file_location("evolearn_run", HERE.parent / "evolearn" / "run.py")
_evolearn = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_evolearn)
read_png = _evolearn.read_png

SYMBOLS = """CB2_Overworld BattleMainCB2 CB2_UpdatePartyMenu gMain gPlayerParty gEnemyParty gBattleMons
gBattleTypeFlags gBattlerControllerFuncs HandleInputChooseMove gDisplayedStringBattle gRngValue
gBattlerByTurnOrder gCurrentTurnActionNumber gPartyMenu gBattleOutcome HandleAction_UseMove
TryDoEventsBeforeFirstTurn HandleTurnActionSelectionState Cmd_switchineffects HandleFaintedMonActions
PrepareBufferDataTransfer gBattleControllerExecFlags gBattlescriptCurrInstr Random VBlankIntr VBlankCB_Battle ZeroPlayerPartyMons ScriptGiveMon SetMonMoveSlot SetMonData
FlagSet Alloc CreateScriptedWildMon StartScriptedWildBattle""".split()

PERSIAN, PORYGON = 53, 137
PAR, BRN = 0x40, 0x10
LIMBER, TRACE, RUN_AWAY, GUTS = 7, 36, 50, 62
CHERI = 133
MARKER = 0x0BADC0DE  # keep in step with ability_cure_test.lua
BATTLE_SEED = 0x1234ABCD  # keep in step with ability_cure_test.lua
# The VBlank handlers that advance the RNG, and the Random() calls each run makes.
VBLANK_CALLS = {"VBlankIntr": 1, "VBlankCB_Battle": 1}
HELPERS = ("TryCureStatusOnEntry", "TryCureStatusInScript")
RAN = "4"  # B_OUTCOME_RAN

# The healthbox PAR icon: its colour, and where it is for battlers 0 and 1.
PAR_COLOUR = (189, 189, 24)
ICON_BOXES = ((142, 97, 162, 105), (20, 30, 52, 38))


def icon_checks(folder, records):
    """At every action menu the PAR icon must agree with the status in memory."""
    problems = []
    for index, record in enumerate((r for r in records if r["kind"] == "menu"), 1):
        rows = read_png(next(folder.glob(f"*-menu{index}.png")))
        for battler, (left, top, right, bottom) in enumerate(ICON_BOXES):
            shown = sum(rows[y][x] == PAR_COLOUR for y in range(top, bottom) for x in range(left, right)) > 40
            paralyzed = bool(record["mons"][battler]["status"] & PAR)
            if shown != paralyzed:
                problems.append(f"menu{index}: battler {battler} PAR icon shown={shown}, paralyzed={paralyzed}")
    return problems

# scenario: (battler that enters, species,
#            stock (status, ability, item) when active, fixed EarthBrown ditto)
# A control has one entry for both: EarthBrown must match stock.
CASES = {
    "lead": (0, PERSIAN, (PAR, LIMBER, 0), (0, LIMBER, 0)),
    "faint": (0, PERSIAN, (PAR, LIMBER, 0), (0, LIMBER, 0)),
    "switch": (0, PERSIAN, (0, LIMBER, 0), (0, LIMBER, 0)),
    "trace-lead": (0, PORYGON, (PAR, LIMBER, 0), (0, LIMBER, 0)),
    "trace-faint": (0, PORYGON, (PAR, LIMBER, 0), (0, LIMBER, 0)),
    "trace-switch": (0, PORYGON, (PAR, LIMBER, 0), (0, LIMBER, 0)),
    "foe-lead": (1, PERSIAN, (PAR, LIMBER, 0), (0, LIMBER, 0)),
    # Stock's berry check runs after a replacement and eats the Cheri Berry.
    "faint-berry": (0, PERSIAN, (0, LIMBER, 0), (0, LIMBER, CHERI)),
    "control-faint": (0, PERSIAN, (BRN, LIMBER, 0), None),
    "control-trace": (0, PORYGON, (PAR, (RUN_AWAY, GUTS), 0), None),
    "link-lead": (0, PERSIAN, (PAR, LIMBER, 0), None),
    "link-faint": (0, PERSIAN, (PAR, LIMBER, 0), None),
    "link-switch": (0, PERSIAN, (0, LIMBER, 0), None),
    "link-trace-lead": (0, PORYGON, (PAR, LIMBER, 0), None),
    "link-trace-faint": (0, PORYGON, (PAR, LIMBER, 0), None),
    "link-trace-switch": (0, PORYGON, (PAR, LIMBER, 0), None),
}
# Cases where stock's own checks cure on entry, so it must print the message too.
STOCK_CURES_ON_ENTRY = {"switch", "link-switch"}
# Cases that enter at battle start, so they run one turn instead of two.
ONE_TURN = {"lead", "trace-lead", "foe-lead", "link-lead", "link-trace-lead"}
# The helper call sites each link case must reach with the battle flagged. Every
# battle start passes "lead"; "switch-in" is Cmd_switchineffects.
LINK_SITES = {
    "link-lead": {"lead"},
    "link-faint": {"lead", "switch-in"},
    "link-switch": {"lead", "switch-in"},
    "link-trace-lead": {"lead"},
    "link-trace-faint": {"lead", "switch-in", "trace"},
    "link-trace-switch": {"lead", "switch-in", "trace"},
}


def symbols(args, rom):
    """Addresses the script needs, and every ROM function for naming callers."""
    text = subprocess.run([tool(args, "nm"), "-n", str(REPO / f"{rom}.elf")], check=True,
                          capture_output=True, text=True).stdout
    found, functions = {}, []
    for parts in (line.split() for line in text.splitlines()):
        if len(parts) == 3:
            found.setdefault(parts[2], []).append(int(parts[0], 16))
            if parts[1] in "tT" and parts[0].startswith("08"):
                functions.append((int(parts[0], 16), parts[2]))
    missing = set(SYMBOLS + ["HandleInputChooseAction"]) - set(found)
    if missing:
        sys.exit(f"{rom}.elf is missing symbols: {sorted(missing)}")
    duplicated = [name for name in SYMBOLS if len(found[name]) > 1]
    if duplicated:
        sys.exit(f"{rom}.elf has more than one of: {duplicated}")
    table = {name: found[name][0] for name in SYMBOLS}
    # Four controllers define it; the player's sits just before HandleInputChooseMove.
    table["HandleInputChooseAction"] = max(a for a in found["HandleInputChooseAction"]
                                           if a < table["HandleInputChooseMove"])
    return table, functions


def caller(functions, address):
    return functions[bisect.bisect(functions, (address, chr(0x10FFFF))) - 1][1]


def vblank_ranges(functions, table):
    starts = [a for a, _ in functions]
    return [(name, table[name], starts[bisect.bisect(starts, table[name])]) for name in VBLANK_CALLS]


def call_sites(args, rom):
    """EarthBrown cure helpers, and {return address: site name} for calls to them."""
    text = subprocess.run([tool(args, "objdump"), "-d", str(REPO / f"{rom}.elf")], check=True,
                          capture_output=True, text=True).stdout
    helpers, sites, function = {}, {}, ""
    for line in text.splitlines():
        label = re.match(r"([0-9a-f]+) <(\w+)>:$", line)
        if label:
            function = label[2]
            if function in HELPERS:
                helpers[function] = int(label[1], 16)
            continue
        call = re.match(r"\s*([0-9a-f]+):.*\sbl\s+[0-9a-f]+ <(\w+)>$", line)
        if call and call[2] in HELPERS and function not in HELPERS:
            site = {"TryDoEventsBeforeFirstTurn": "lead", "Cmd_switchineffects": "switch-in"}.get(function, "trace")
            sites[int(call[1], 16) + 4] = site
    return list(helpers.values()), sites


def cursor_checks(rom, scenario, sites, calls):
    """Flagged helper calls must leave the script cursor as they found it."""
    if scenario not in LINK_SITES:
        return [], ""
    if not sites:
        # Only a build from before the fix may lack the helpers.
        missing = ["no cure helpers found"] if rom == "pokeearthbrown" else []
        return missing, " cursor=no-helpers"
    problems, reached = [], set()
    for site, flag, before, after in calls:
        if flag:
            reached.add(sites[site])
            if after != MARKER:
                problems.append(f"{sites[site]} call wrote the cursor in a link battle: "
                                f"0x{before:08X} -> 0x{after:08X}")
    unmet = LINK_SITES[scenario] - reached
    if unmet:
        problems.append(f"flagged helper call never seen at: {sorted(unmet)}")
    return sorted(set(problems)), f" cursor_calls={sum(c[1] for c in calls)}:{','.join(sorted(reached))}"


def battlers(fields):
    return {int(fields[i]): {"species": int(fields[i + 1]), "status": int(fields[i + 2]),
                             "ability": int(fields[i + 3]), "item": int(fields[i + 4])}
            for i in (0, 5)}


def parse(log, functions=()):
    records, result, randoms = [], {}, []
    if not log.exists():
        return records, result
    # Per handler: runs begun since counting started, and Random() calls in the latest.
    runs, calls = dict.fromkeys(VBLANK_CALLS, 0), dict.fromkeys(VBLANK_CALLS, 0)
    vblank_calls, miscounts, sites = 0, [], set()
    # Battle callbacks in the current VBlankIntr, which lasts until the next one
    # begins. Those before the first entry belong to a VBlankIntr already under
    # way when counting started.
    callbacks, repeats = 0, []
    # Whether the current VBlankIntr has made its own Random() call, after which
    # no battle callback can begin in it. Before the first entry it is the one
    # under way when counting started.
    intr_called, disorders = False, []

    def current_intr():
        return (f"VBlankIntr run {runs['VBlankIntr']}" if runs["VBlankIntr"]
                else "the VBlankIntr under way when counting started")

    def check_run(name, over):
        # Run 0 is one already under way when counting started, and the log can
        # end inside a run: neither has to have made its call, only no extra one.
        expected = VBLANK_CALLS[name]
        if calls[name] > expected or (over and runs[name] and calls[name] < expected):
            problem = f"{name} run {runs[name]} made {calls[name]} Random() calls, expected {expected}"
            if problem not in miscounts:  # a finished run can be checked twice
                miscounts.append(problem)

    for line in log.read_text(errors="replace").splitlines():
        kind, *fields = line.split("|")
        if kind == "rand":
            if functions:
                randoms.append(caller(functions, int(fields[0], 16)))
        elif kind == "enter":
            if functions:
                check_run(fields[0], over=True)
                runs[fields[0]] += 1
                calls[fields[0]] = 0
                if fields[0] == "VBlankIntr":
                    callbacks, intr_called = 0, False
                else:
                    callbacks += 1
                    if callbacks > 1:
                        repeats.append(f"{current_intr()} ran VBlankCB_Battle more than once")
                    if intr_called:
                        disorders.append(f"{current_intr()} ran VBlankCB_Battle after its own Random() call")
        elif kind == "vblank":
            if functions:
                name = caller(functions, int(fields[0], 16))
                if fields[0] not in sites:
                    sites.add(fields[0])
                    result.setdefault("vblank", []).append(name)
                calls[name] += 1
                vblank_calls += 1
                if name == "VBlankIntr":
                    intr_called = True
                # A call with no entry before the first VBlankIntr entry: counting
                # started inside a battle callback, so that interrupt has had one.
                if name == "VBlankCB_Battle" and not runs["VBlankIntr"] and not callbacks:
                    callbacks = 1
                    # With no entry to check, the call itself shows the order.
                    if intr_called:
                        disorders.append(f"{current_intr()} recorded a VBlankCB_Battle Random() call "
                                         "after its own Random() call")
                # VBlankIntr calls Random() after the battle callback returns,
                # so a callback in this interrupt is over and must have made its
                # call, even if the log ends before the next run of it.
                elif name == "VBlankIntr" and callbacks:
                    check_run("VBlankCB_Battle", over=True)
        elif kind == "cursor":
            result.setdefault("cursor", []).append(
                (int(fields[0], 16), int(fields[1]), int(fields[2], 16), int(fields[3], 16)))
        elif kind == "msg":
            records.append({"kind": kind, "frame": int(fields[0]), "text": fields[1]})
        elif kind in ("move", "menu"):
            record = {"kind": kind, "rng": fields[-1], "vblank": int(fields[-2])}
            # Only calls seen above may be taken off the RNG.
            if functions and record["vblank"] != vblank_calls:
                miscounts.append(f"{kind} sample counts {record['vblank']} VBlank calls, "
                                 f"the log has {vblank_calls}")
            if kind == "move":
                record["mover"] = int(fields[0])
                fields = fields[1:]
            record["mons"] = battlers(fields)
            record["logic"] = tuple(randoms)
            records.append(record)
        elif kind == "end":
            result["outcome"] = fields[0]
            result["party"] = [int(v) for v in fields[1:]]
        elif kind in ("done", "error"):
            # Every one is kept, so a repeated completion record is seen.
            result.setdefault(kind, []).append("|".join(fields))
        else:
            result[kind] = "|".join(fields)
    if functions:
        for name in VBLANK_CALLS:
            check_run(name, over=False)
    result["miscounts"] = miscounts
    result["repeats"] = repeats
    result["disorders"] = disorders
    return records, result


def completion_problems(result):
    """Why a parsed log is not a finished, error-free run. Empty if it is one.

    The live runner and offline_controls.py both use this.
    """
    if not result:
        return ["script never ran: no log"]
    done = result.get("done", [])
    problems = [f"script logged an error: {error}" for error in result.get("error", [])]
    if not done:
        problems.append("script did not finish: no done record")
    elif done != ["1"]:
        problems.append(f"wanted exactly one done|1, got {', '.join('done|' + value for value in done)}")
    return problems


def logic_advances(record):
    """RNG advances from the battle seed to this sample that VBlank did not make.

    None if the value cannot be reached from the seed, as after a reseed.
    """
    value, target = BATTLE_SEED, int(record["rng"], 16)
    for count in range(1 << 20):
        if value == target:
            return count - record["vblank"]
        value = (value * 0x41C64E6D + 0x6073) & 0xFFFFFFFF  # Random()
    return None


def turns(records):
    """Who moved, and which game-logic Random() calls had been made, at each move and menu."""
    return [(r["kind"], r.get("mover"), r["logic"]) for r in records if r["kind"] != "msg"]


def describe(record, battler):
    where = "the action menu" if record["kind"] == "menu" else f"battler {record['mover']}'s move"
    return where, record["mons"][battler]


def judge(kind, scenario, records, result):
    battler, species, stock, fixed = CASES[scenario]
    status, ability, item = fixed if kind == "earthbrown" and fixed else stock
    problems = []
    miscounts = result.get("miscounts")
    if miscounts:
        problems.append(f"VBlank call count: {miscounts[0]} ({len(miscounts)} in all)")
    repeats = result.get("repeats")
    if repeats:
        problems.append(f"VBlank callback count: {repeats[0]} ({len(repeats)} in all)")
    disorders = result.get("disorders")
    if disorders:
        problems.append(f"VBlank callback order: {disorders[0]} ({len(disorders)} in all)")
    sampled = [i for i, r in enumerate(records)
               if r["kind"] != "msg" and r["mons"][battler]["species"] == species]
    if not sampled:
        return problems + [f"species {species} never became active"], "", None
    first = sampled[0]
    where, mon = describe(records[first], battler)
    abilities = ability if isinstance(ability, tuple) else (ability,)
    if mon["status"] != status:
        problems.append(f"status 0x{mon['status']:02X} when active, wanted 0x{status:02X}")
    if mon["ability"] not in abilities:
        problems.append(f"ability {mon['ability']} when active, wanted {abilities}")
    if mon["item"] != item:
        problems.append(f"held item {mon['item']} when active, wanted {item}")

    before = [r["text"] for r in records[:first] if r["kind"] == "msg"]
    said_cured = any("cured its" in text for text in before)
    cures_now = bool(kind == "earthbrown" and fixed) or scenario in STOCK_CURES_ON_ENTRY
    if said_cured != cures_now:
        problems.append(f"cure message before the Pokemon was active: {said_cured}, wanted {cures_now}")
    if scenario.startswith(("trace", "link-trace", "control-trace")) and not any("TRACED" in t for t in before):
        problems.append("no Trace message before the Pokemon was active")

    # When the status did clear, as a move count after entry.
    cured_at = "never"
    moves = 0
    for r in records[first:]:
        if r["kind"] == "msg":
            continue
        if r["mons"][battler]["species"] == species and r["mons"][battler]["status"] == 0:
            cured_at = "entry" if moves == 0 and r is records[first] else f"after {moves} move(s)"
            break
        moves += r["kind"] == "move"

    menus = sum(r["kind"] == "menu" for r in records)
    wanted_menus = 2 if scenario in ONE_TURN else 3
    if menus != wanted_menus or result.get("outcome") != RAN:
        problems.append(f"battle did not continue: {menus} menus (wanted {wanted_menus}), "
                        f"outcome {result.get('outcome')}")
    order = "".join(str(r["mover"]) for r in records if r["kind"] == "move")
    detail = (f"active at {where}: status=0x{mon['status']:02X} ability={mon['ability']} item={mon['item']} "
              f"random_calls={len(records[first]['logic'])} cured={cured_at} moves={order or '-'}")
    advances = [logic_advances(r) for r in records if r["kind"] != "msg"]
    return problems, detail, {"first_logic": records[first]["logic"], "turns": turns(records),
                              "advances": advances, "order": order,
                              "vblank_sites": sorted(result.get("vblank", []))}


def compare(scenario, kind, seen, stock):
    """Against stock in the same scenario."""
    if seen is None or stock is None:
        return ["no stock result to compare with"]
    problems = []
    # The entry cure itself uses no random numbers.
    if seen["first_logic"] != stock["first_logic"]:
        problems.append(f"Random() calls before active differ: {seen['first_logic']} vs {stock['first_logic']}")
    if CASES[scenario][3] is None or scenario in STOCK_CURES_ON_ENTRY:
        if seen["turns"] != stock["turns"]:
            problems.append(f"turn order or Random() calls differ from stock: {seen['order']} vs {stock['order']}")
    # A new Random() call inside VBlank would otherwise be taken off with the rest.
    if seen["vblank_sites"] != stock["vblank_sites"]:
        problems.append(f"VBlank Random() call sites differ from stock: "
                        f"{seen['vblank_sites']} vs {stock['vblank_sites']}")
    # Nothing is cured early here, so apart from VBlank the RNG moves as in stock.
    if CASES[scenario][3] is None and (None in seen["advances"] or seen["advances"] != stock["advances"]):
        problems.append(f"RNG advances outside VBlank differ from stock: "
                        f"{seen['advances']} vs {stock['advances']}")
    # The paralyzed lead is four times slower, so stock lets the foe move first.
    elif kind == "earthbrown" and scenario == "lead":
        if (stock["order"][:1], seen["order"][:1]) != ("1", "0"):
            problems.append(f"first mover: stock {stock['order'][:1]}, EarthBrown {seen['order'][:1]}, "
                            "wanted 1 and 0")
    return problems


def run(args, work, rom, scenario, stub, syms):
    sym, functions, (helpers, sites) = syms
    kind = "earthbrown" if Path(rom).name == "pokeearthbrown" else "stock"
    folder = work / f"{rom.replace('/', '_').replace(chr(92), '_')}-{scenario}"
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir()
    path = Path(shutil.copy(REPO / f"{rom}.gba", folder))
    log, script = folder / "run.log", work / "autorun.lua"
    table = ",".join(f"{k}={v}" for k, v in sym.items())
    vblank = ",".join(f"{{'{name}',{start},{end}}}" for name, start, end in vblank_ranges(functions, sym))
    cfg = (f"local CFG = {{scenario='{scenario}', log=[[{log}]], dir=[[{folder.as_posix()}]], "
           f"stub={{{','.join(map(str, stub))}}}, sym={{{table}}}, "
           f"vblank={{{vblank}}}, "
           f"helpers={{{','.join(map(str, helpers))}}}, returns={{{','.join(map(str, sites))}}}}}\n")
    script.write_text(cfg + (HERE / "ability_cure_test.lua").read_text())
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
                time.sleep(0.5)
        finally:
            if process.poll() is None:
                process.kill()  # only the mGBA process started here
                process.wait()
    finally:
        if saved is None:
            settings.unlink(missing_ok=True)
        else:
            settings.write_bytes(saved)
    records, result = parse(log, functions)
    unfinished = completion_problems(result)
    if unfinished:
        return kind, [f"{problem} (see {log})" for problem in unfinished], "", None
    problems, detail, seen = judge(kind, scenario, records, result)
    cursor_problems, cursor_detail = cursor_checks(rom, scenario, sites, result.get("cursor", []))
    return kind, cursor_problems + icon_checks(folder, records) + problems, detail + cursor_detail, seen


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--mgba", default=r"C:\mGBA-0.11.0\mGBA.exe")
    parser.add_argument("--msys", default=r"C:\msys64")
    parser.add_argument("--workdir", default=str(REPO / "build" / "abilitycure-test"),
                        help="must be outside %%TEMP%%, or mGBA stops on a warning dialog")
    parser.add_argument("--roms", nargs="+", default=["pokefirered_rev1", "pokeearthbrown"],
                        help="stock must come first: the others are compared with it")
    parser.add_argument("--scenarios", nargs="+", default=list(CASES), choices=list(CASES))
    parser.add_argument("--timeout", type=int, default=240, help="seconds per mGBA run")
    args = parser.parse_args()

    work = Path(args.workdir)
    work.mkdir(parents=True, exist_ok=True)
    stub = build_stub(args, work)
    scratch.preflight("abilitycure", args.roms,
                      (HERE / "ability_cure_test.lua").read_text(encoding="utf-8"), stub)
    tables = {rom: (*symbols(args, rom), call_sites(args, rom)) for rom in args.roms}
    stock, failed = {}, {rom: 0 for rom in args.roms}
    for scenario in args.scenarios:
        for rom in args.roms:
            try:
                kind, problems, detail, seen = run(args, work, rom, scenario, stub, tables[rom])
                if kind == "stock":
                    stock[scenario] = seen
                elif seen:
                    problems = problems + compare(scenario, kind, seen, stock.get(scenario))
            except (OSError, ValueError, KeyError, IndexError) as error:
                problems, detail = [repr(error)], ""
            failed[rom] += bool(problems)
            verdict = "FAIL: " + "; ".join(problems) if problems else "PASS"
            print(f"{scenario:<17} {rom}  {detail}  {verdict}", flush=True)
    for rom, count in failed.items():
        print(f"{rom}: {len(args.scenarios) - count}/{len(args.scenarios)} passed")
    sys.exit(1 if any(failed.values()) else 0)


if __name__ == "__main__":
    main()
