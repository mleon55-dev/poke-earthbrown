#!/usr/bin/env python3
"""Flame Body / Magma Armor Egg hatching test, EarthBrown and stock FireRed 1.1.

    make earthbrown compare_firered_rev1
    python tests/eggspeed/run.py
    python tests/eggspeed/run.py --rom pokefirered_rev1 --expect stock

--rom names a ROM and its matching ELF without the extension. --expect says
whether that build should have the faster hatching; running --expect bonus on a
build without it must fail.

One job per case, plus "interval" (two whole 255-step intervals walked from a new
game), "save" then "resume" (saved through the Start menu, resumed in a new mGBA
process) and, with --fixture, "existing" (a save made by the build before this
change; bonus builds only). "--write-fixture PATH" keeps the "save" job's save.

Button input drives the new game, every step, the hatch scene, the save and
Continue. Fixtures, set by calling game functions or writing memory: the party
(ScriptGiveMon, ScriptGiveEgg, the egg hatch counters, a fainted HP of 0) and,
except in "interval", the Day Care step counter placed near the boundary.

Each job is one mGBA process, run from a private copy of the portable folder.
"""
import argparse
import importlib.util
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.append(str(HERE.parent))
import scratch  # noqa: E402  (tests/scratch.py)
REPO = HERE.parents[1]


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


roamer = load("roamer_run", HERE.parent / "roamer" / "run.py")
tickets = load("tickets_run", HERE.parent / "eventtickets" / "run.py")

SYMBOLS = """CB2_Overworld CB2_ContinueSavedGame CB2_EnterFieldFromQuestLog EggHatch gMain gSaveBlock1Ptr
gPlayerParty gPlayerPartyCount gSpecialVar_0x8004 sLockFieldControls gQuestLogState gSaveCounter gSaveFileStatus
sStartMenuCursorPos sStartMenuOrder GetMonData3 SetMonData GetMonAbility ScriptGiveMon ScriptGiveEgg""".split()

CONSTANTS = """SPECIES_MEWTWO SPECIES_MAGMAR SPECIES_CAMERUPT SPECIES_SLUGMA SPECIES_TOGEPI SPECIES_PICHU
SPECIES_CLEFFA ABILITY_PRESSURE ABILITY_FLAME_BODY ABILITY_MAGMA_ARMOR MON_DATA_SPECIES MON_DATA_IS_EGG
MON_DATA_FRIENDSHIP MON_DATA_HP""".split()

CASES = "none flame magma nonlead fainted both eggholder lastcycle odd multi".split()


def constants(args):
    """Numeric values, taken from the project's headers by the preprocessor."""
    source = "".join(f'#include "constants/{h}.h"\n' for h in ("species", "abilities", "pokemon"))
    source += "".join(f"@@{index} {name}\n" for index, name in enumerate(CONSTANTS))
    msys = Path(args.msys) / "usr" / "bin"
    env = dict(os.environ, PATH=str(msys) + os.pathsep + os.environ["PATH"])
    text = subprocess.run([str(msys / "cpp.exe"), "-P", "-I", "include", "-"], input=source, cwd=REPO, env=env,
                          check=True, capture_output=True, text=True).stdout
    values = {}
    for line in text.splitlines():
        if line.startswith("@@"):
            index, expression = line[2:].split(" ", 1)
            values[CONSTANTS[int(index)]] = eval(expression, {"__builtins__": {}})
    missing = set(CONSTANTS) - set(values)
    if missing:
        sys.exit(f"constants not found: {sorted(missing)}")
    return values


def symbols(args, rom):
    listing = subprocess.run([roamer.tool(args, "nm"), f"{rom}.elf"], check=True, capture_output=True, text=True).stdout
    found = {p[2]: int(p[0], 16) for p in (line.split() for line in listing.splitlines())
             if len(p) == 3 and p[2] in SYMBOLS}
    missing = set(SYMBOLS) - set(found)
    if missing:
        sys.exit(f"{rom}.elf is missing symbols: {sorted(missing)}")
    return found


def run_job(args, mgba, folder, config, save):
    """One mGBA process. save is the .sav to continue, or None for a new game."""
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    if save and not save.exists():
        raise RuntimeError(f"no save to continue: {save}")
    path = Path(shutil.copy(f"{args.rom}.gba", folder / "game.gba"))
    if save:
        shutil.copy(save, path.with_suffix(".sav"))
    log, script = folder / "run.log", folder / "autorun.lua"
    config = dict(config, log=str(log), dir=folder.as_posix())
    script.write_text("local CFG = " + tickets.lua(config) + "\n"
                      + (HERE / "egg_speed_test.lua").read_text(encoding="utf-8"), encoding="utf-8")
    (mgba.parent / "qt.ini").write_text(roamer.autorun_entry(script))
    command = [str(mgba)]
    for option in ("videoSync=0", "audioSync=0", "mute=1", "fpsTarget=2400"):
        command += ["-C", option]
    process = subprocess.Popen(command + [str(path)])
    try:
        deadline = time.time() + args.timeout
        while time.time() < deadline and process.poll() is None and "done" not in tickets.read_log(log):
            time.sleep(0.5)
    finally:
        if process.poll() is None:
            process.kill()  # only the mGBA process started here
            process.wait()
    result = tickets.read_log(log)
    if "error" in result or "done" not in result:
        reason = result.get("error") or ("script ran but did not finish" if result else "script never ran")
        raise RuntimeError(f"{reason} (see {log})")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--mgba", default=r"C:\mGBA-0.11.0\mGBA.exe")
    parser.add_argument("--msys", default=r"C:\msys64")
    parser.add_argument("--rom", default=str(REPO / "pokeearthbrown"), help="ROM and ELF, without extension")
    parser.add_argument("--expect", choices=("bonus", "stock"), default="bonus")
    parser.add_argument("--fixture", help="a save made by the build before this change")
    parser.add_argument("--write-fixture", help="copy the save job's save here")
    parser.add_argument("--workdir", default=str(REPO / "build" / "eggspeed-test"),
                        help="must be outside %%TEMP%%, or mGBA stops on a warning dialog")
    parser.add_argument("--jobs", nargs="+", help="default: all. resume needs the save job's save.")
    parser.add_argument("--timeout", type=int, default=600, help="seconds per mGBA run")
    args = parser.parse_args()
    args.rom = str(Path(args.rom).resolve())

    work = Path(args.workdir).resolve()
    work.mkdir(parents=True, exist_ok=True)
    copy = work / "mgba"
    if not copy.exists():
        shutil.copytree(Path(args.mgba).parent, copy)
    mgba = copy / Path(args.mgba).name

    const = constants(args)
    syms = symbols(args, args.rom)
    stub = list(roamer.build_stub(args, work))
    scratch.preflight("eggspeed", [args.rom],
                      (HERE / "egg_speed_test.lua").read_text(encoding="utf-8"), stub, {"SCRATCH": 4})

    # name: (phase, save to continue, options)
    table = {name: ("case", None, {"case": name}) for name in CASES}
    table["interval"] = ("interval", None, {})
    table["save"] = ("save", None, {})
    table["resume"] = ("resume", work / "save" / "game.sav", {"from": args.expect})
    if args.fixture:
        if args.expect != "bonus":
            parser.error("--fixture is for a bonus build")
        table["existing"] = ("resume", Path(args.fixture).resolve(), {"from": "stock"})

    failed, run = 0, args.jobs or list(table)
    for name in run:
        phase, save, options = table[name]
        config = {"phase": phase, "sym": syms, "const": const, "stub": stub,
                  "opts": dict(options, expect=args.expect)}
        try:
            result = run_job(args, mgba, work / name, config, save)
        except RuntimeError as error:
            failed += 1
            print(f"FAIL {name}: {error}", flush=True)
            continue
        counters = [line.split("=", 1)[1] for line in
                    (work / name / "run.log").read_text().splitlines() if line.startswith("cycle=")]
        print(f"ok   {name}: {result['checks']} checks; " + " -> ".join(counters), flush=True)
        if name == "save" and args.write_fixture:
            Path(args.write_fixture).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(work / "save" / "game.sav", args.write_fixture)
    print(f"{len(run) - failed}/{len(run)} jobs passed ({args.expect})")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
