#!/usr/bin/env python3
"""Eevee's time-based evolutions in EarthBrown, in mGBA.

    make compare_firered_rev1
    make earthbrown
    python tests/eeveeevo/run.py [--prechange <earlier EarthBrown>]

Uses the clock test's harness (tests/clock). Each job is one mGBA process; see
eevee_test.lua for what is driven by input and what is a fixture. "none" jobs
run the copy of the ROM to which mGBA gives no RTC, so the game keeps time on
its frame counter. "virtual" jobs use the clock test's virtual RTC. A "restore"
job continues the save its "keep" job made. "stock" jobs are the FireRed 1.1
control. --prechange names an EarthBrown ROM and ELF (without the extension)
built before these evolutions, as a second control.
"""
import argparse
import datetime
import importlib.util
import shutil
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.append(str(HERE.parent))
import scratch  # noqa: E402  (tests/scratch.py)
REPO = HERE.parents[1]

spec = importlib.util.spec_from_file_location("lighting_run", HERE.parent / "lighting" / "run.py")
lighting = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lighting)
clock, roamer, tickets = lighting.clock, lighting.roamer, lighting.tickets

SYMBOLS = """gPlayerParty GetMonData3 SetMonData ZeroPlayerPartyMons ScriptGiveMon SetMonMoveSlot AddBagItem FlagSet
EnableNationalPokedex GetEvolutionTargetSpecies EvolutionScene CB2_EvolutionSceneUpdate CB2_BagMenuRun
CB2_UpdatePartyMenu BattleMainCB2 Task_BagMenu_HandleInput Task_StartMenuHandleInput Task_HandleChooseMonInput
CreateScriptedWildMon StartScriptedWildBattle SetWarpDestination DoWarp gPartyMenu""".split()

DAY_SECONDS = 86400
NOON = int((datetime.datetime(2026, 12, 28, 12) - datetime.datetime(2000, 1, 1)).total_seconds())
ESPEON, UMBREON = 196, 197


def script():
    """The clock test with the Eevee phases ahead of its runner."""
    base = (HERE.parent / "clock" / "clock_test.lua").read_text(encoding="utf-8")
    head, mark, tail = base.partition(lighting.RUNNER)
    assert mark, "clock_test.lua no longer has the runner where expected"
    return head + (HERE / "eevee_test.lua").read_text(encoding="utf-8") + mark + tail


def jobs(args):
    """name: (ROM, phase, job whose save to continue, options(previous results))"""
    def new(**extra):
        return lambda _: dict(extra, new=True)

    def chip(**extra):
        return new(rtc={"seconds": NOON}, **extra)

    def restore(species, hour, minute, off=None):
        """Continue a keep job. off: seconds the virtual chip advanced since its save."""
        def options(source):
            opts = {"species": species, "from": hour, "fromMinute": minute}
            if off is not None:
                opts["rtc"] = {"seconds": source["stored"][4] + off}
            return opts
        return options

    table = {
        "boundary": ("none", "boundary", None, new()),
        "friendship": ("none", "friendship", None, new()),
        "unset": ("none", "unset", None, new()),
        "battles": ("none", "battles", None, new()),
        "cancel": ("none", "cancel", None, new()),
        "nodex": ("none", "nodex", None, new()),
        "source-rtc": ("earthbrown", "source", None, chip()),
        "source-soft": ("none", "source", None, new()),
        "crossing-soft": ("none", "crossing", None, new()),
        "keep-day-soft": ("none", "keep", None, new(hour=19, minute=30)),
        "load-day-soft": ("none", "restore", "keep-day-soft", restore(ESPEON, 19, 30)),
        "keep-night-soft": ("none", "keep", None, new(hour=4, minute=30)),
        "load-night-soft": ("none", "restore", "keep-night-soft", restore(UMBREON, 4, 30)),
        # The chip moved on 20 minutes while the console was off, across a boundary.
        "keep-day-rtc": ("earthbrown", "keep", None, chip(hour=19, minute=50)),
        "load-night-rtc": ("earthbrown", "restore", "keep-day-rtc", restore(UMBREON, 20, 9, off=20 * 60)),
        "keep-night-rtc": ("earthbrown", "keep", None, chip(hour=4, minute=50)),
        "load-day-rtc": ("earthbrown", "restore", "keep-night-rtc", restore(ESPEON, 5, 9, off=20 * 60)),
        "stock-control": ("stock", "control", None, new()),
    }
    if args.prechange:
        table["prechange-control"] = ("prechange", "control", None, new())
    return table


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--mgba", default=r"C:\mGBA-0.11.0\mGBA.exe")
    parser.add_argument("--msys", default=r"C:\msys64")
    parser.add_argument("--stock", default=str(REPO / "pokefirered_rev1"))
    parser.add_argument("--earthbrown", default=str(REPO / "pokeearthbrown"))
    parser.add_argument("--prechange", help="an EarthBrown ROM and ELF from before these evolutions")
    parser.add_argument("--workdir", default=str(REPO / "build" / "eevee-test"),
                        help="must be outside %%TEMP%%, or mGBA stops on a warning dialog")
    parser.add_argument("--jobs", nargs="+", help="default: all. A restore job needs its keep job's save.")
    parser.add_argument("--timeout", type=int, default=600, help="seconds per mGBA run")
    args = parser.parse_args()

    work = Path(args.workdir).resolve()
    work.mkdir(parents=True, exist_ok=True)
    copy = work / "mgba"
    if not copy.exists():
        shutil.copytree(Path(args.mgba).parent, copy)
    mgba = copy / Path(args.mgba).name

    source_text = script()
    grid = clock.bedroom_grid()
    stub = list(roamer.build_stub(args, work))
    maps = lighting.map_numbers()
    roms = {"stock": args.stock, "earthbrown": args.earthbrown, "prechange": args.prechange,
            "none": clock.without_rtc(work, args.earthbrown)}
    table = jobs(args)
    syms, results = {}, {}
    failed, checks, run = 0, 0, args.jobs or list(table)
    for name in run:
        build, phase, source, options = table[name]
        started = time.time()
        try:
            if build not in syms:
                names = SYMBOLS + clock.SYMBOLS + (clock.CLOCK_SYMBOLS if build != "stock" else [])
                scratch.preflight("eeveeevo", [args.earthbrown if build == "none" else roms[build]], source_text,
                                  stub, {"SCRATCH": 4})
                syms[build] = clock.symbols(args, roms[build], names)
            save = None
            if source:
                save = work / source / "game.sav"
                if source not in results:  # an earlier run's job
                    records = clock.saved_records(save)
                    results[source] = {"stored": records[max(records)]}
            config = {"phase": phase, "opts": options(results.get(source)), "sym": syms[build][0],
                      "text": syms[build][1], "grid": grid, "stub": stub, "maps": maps, "const": {}}
            result = lighting.run_job(args, mgba, roms[build], work / name, config, save, source_text)
            detail = ""
            if phase == "keep":
                problems, result["stored"], slot = clock.check_slots(result, work / name / "game.sav", None)
                if problems:
                    raise RuntimeError("; ".join(problems))
                detail = f"slot={slot} saved={clock.clock_text(result['stored'][2])}"
            results[name] = result
            checks += int(result["checks"])
            verdict = f"PASS  {result['checks']:>3} checks  {detail}{clock.measurements(result)}"
        except (RuntimeError, OSError, ValueError, KeyError) as error:
            failed += 1
            verdict = f"FAIL: {error}"
        print(f"{name:<18} {build:<10} {time.time() - started:4.0f}s  {verdict}", flush=True)

    print(f"{len(run)} jobs, {checks} checks in the passing jobs, {failed} failed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
