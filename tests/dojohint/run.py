#!/usr/bin/env python3
"""Fighting Dojo breeding hint test, EarthBrown.

    make earthbrown
    python tests/dojohint/run.py

For each Dojo reward, on its own save: "get" beats the Karate Master, takes the
reward, hears the hint and is refused the other ball; "reload" hears it again
after Continue; "breed" deposits the reward with a Ditto, collects and hatches
the egg; three "evolve" jobs level that Tyrogue to 19 and 20 with Attack above,
below and equal to Defense.

Button input drives the battle, the gift, every conversation, the deposit, the
egg, the hatch, the Rare Candy and the saves. Fixtures: warps between places, a
level 100 Mewtwo, the Ditto, the National Dex, the Four Island rival scene
marked done, the Day Care step and hatch counters set one step short, and
Tyrogue's IVs, EVs, level 18 experience and the Rare Candies.

Each job is one mGBA process, run from a private copy of the portable folder.
"""
import argparse
import importlib.util
import json
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.append(str(HERE.parent))
import scratch  # noqa: E402  (tests/scratch.py)
REPO = HERE.parents[1]

spec = importlib.util.spec_from_file_location("fossil_run", HERE.parent / "fossilreward" / "run.py")
fossil = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fossil)
roamer, tickets = fossil.roamer, fossil.tickets

# The fossil harness's loaders read these.
fossil.SYMBOLS = """CB2_Overworld CB2_ContinueSavedGame CB2_EnterFieldFromQuestLog CB2_BagMenuRun EnterHallOfFame
gMain gSaveBlock1Ptr gSaveBlock2Ptr gObjectEvents gPlayerParty gPlayerPartyCount gPokemonStoragePtr
sLockFieldControls gQuestLogState gSaveCounter gSaveFileStatus sStartMenuCursorPos sStartMenuOrder gPartyMenu
ScriptMenu_YesNo ScriptMenu_Multichoice ShowFieldMessage ScriptGiveMon VarSet VarGet SetWarpDestination DoWarp
AddBagItem EnableNationalPokedex SetMonData CalculateMonStats""".split()
fossil.CONSTANTS = """SPECIES_MEWTWO SPECIES_DITTO SPECIES_TYROGUE SPECIES_HITMONLEE SPECIES_HITMONCHAN
SPECIES_HITMONTOP ITEM_RARE_CANDY FLAG_GOT_HITMON_FROM_DOJO VAR_MAP_SCENE_FOUR_ISLAND MON_DATA_EXP
MON_DATA_ATK_IV MON_DATA_DEF_IV MON_DATA_ATK_EV MON_DATA_DEF_EV""".split()
fossil.MAPS = {"DOJO": "SaffronCity_Dojo", "ISLAND": "FourIsland", "CARE": "FourIsland_PokemonDayCare"}


def constants(args):
    """Like the fossil harness's, with the Pokémon data fields too."""
    real = subprocess.run

    def with_pokemon_header(command, **kwargs):
        kwargs["input"] = '#include "constants/pokemon.h"\n' + kwargs["input"]
        return real(command, **kwargs)

    fossil.subprocess.run = with_pokemon_header
    try:
        return fossil.constants(args)
    finally:
        fossil.subprocess.run = real


def symbols(args, rom):
    listing = subprocess.run([roamer.tool(args, "nm"), f"{rom}.elf"], check=True, capture_output=True, text=True).stdout
    found, texts = {}, {}
    for parts in (line.split() for line in listing.splitlines()):
        if len(parts) != 3:
            continue
        address, name = int(parts[0], 16), parts[2]
        if name in fossil.SYMBOLS:
            found[name] = address
        if name.startswith(("SaffronCity_Dojo_Text_", "DayCare_Text_")):
            texts[address] = name
    missing = set(fossil.SYMBOLS) - set(found)
    if missing:
        sys.exit(f"{rom}.elf is missing symbols: {sorted(missing)}")
    return found, texts


def run_job(args, mgba, folder, config, save):
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    if save and not save.exists():
        raise RuntimeError(f"no save to continue: {save}")
    path = Path(shutil.copy(f"{args.earthbrown}.gba", folder / "game.gba"))
    if save:
        shutil.copy(save, path.with_suffix(".sav"))
    log, script = folder / "run.log", folder / "autorun.lua"
    config = dict(config, log=str(log), dir=folder.as_posix())
    script.write_text("local CFG = " + tickets.lua(config) + "\n"
                      + (HERE / "dojo_hint_test.lua").read_text(encoding="utf-8"), encoding="utf-8")
    (mgba.parent / "qt.ini").write_text(roamer.autorun_entry(script))
    command = [str(mgba)]
    for option in ("videoSync=0", "audioSync=0", "mute=1", "fpsTarget=2400"):
        command += ["-C", option]
    process = subprocess.Popen(command + [str(path)])
    try:
        deadline = fossil.time.time() + args.timeout
        while fossil.time.time() < deadline and process.poll() is None and "done" not in tickets.read_log(log):
            fossil.time.sleep(0.5)
    finally:
        if process.poll() is None:
            process.kill()  # only the mGBA process started here
            process.wait()
    result = tickets.read_log(log)
    if "error" in result or "done" not in result:
        reason = result.get("error") or ("script ran but did not finish" if result else "script never ran")
        raise RuntimeError(f"{reason} (see {log})")
    return result


def jobs():
    """name: (phase, job whose save to continue, options)"""
    table = {}
    for reward in ("lee", "chan"):
        table[f"{reward}-get"] = ("get", None, {"reward": reward})
        table[f"{reward}-reload"] = ("reload", f"{reward}-get", {"reward": reward})
        table[f"{reward}-breed"] = ("breed", f"{reward}-get", {"reward": reward})
        for relation in ("gt", "lt", "eq"):
            table[f"{reward}-evolve-{relation}"] = ("evolve", f"{reward}-breed",
                                                    {"reward": reward, "relation": relation})
    return table


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--mgba", default=r"C:\mGBA-0.11.0\mGBA.exe")
    parser.add_argument("--msys", default=r"C:\msys64")
    parser.add_argument("--earthbrown", default=str(REPO / "pokeearthbrown"))
    parser.add_argument("--workdir", default=str(REPO / "build" / "dojohint-test"),
                        help="must be outside %%TEMP%%, or mGBA stops on a warning dialog")
    parser.add_argument("--jobs", nargs="+", help="default: all. A job needs the save of the job it continues.")
    parser.add_argument("--timeout", type=int, default=600, help="seconds per mGBA run")
    args = parser.parse_args()

    work = Path(args.workdir).resolve()
    work.mkdir(parents=True, exist_ok=True)
    copy = work / "mgba"
    if not copy.exists():
        shutil.copytree(Path(args.mgba).parent, copy)
    mgba = copy / Path(args.mgba).name

    const = constants(args)
    numbers, grids = fossil.map_data()
    syms, texts = symbols(args, args.earthbrown)
    stub = list(roamer.build_stub(args, work))
    scratch.preflight("dojohint", [args.earthbrown],
                      (HERE / "dojo_hint_test.lua").read_text(encoding="utf-8"), stub, {"SCRATCH": 4})
    table = jobs()
    failed, checks, run = 0, 0, args.jobs or list(table)
    for name in run:
        phase, source, options = table[name]
        started = fossil.time.time()
        try:
            config = {"phase": phase, "opts": options, "sym": syms, "text": texts,
                      "const": const, "map": numbers, "grid": grids, "stub": stub}
            save = work / source / "game.sav" if source else None
            result = run_job(args, mgba, work / name, config, save)
            checks += int(result["checks"])
            detail = "  ".join(f"{key}={result[key]}" for key in ("eggTries", "eggCycles", "tyrogue", "stats") if key in result)
            verdict = f"PASS  {result['checks']:>3} checks  party={result['party']}  {detail}"
        except (RuntimeError, OSError, ValueError, KeyError) as error:
            failed += 1
            verdict = f"FAIL: {error}"
        print(f"{name:<18} {fossil.time.time() - started:4.0f}s  {verdict}", flush=True)

    print(f"{len(run)} jobs, {checks} checks in the passing jobs, {failed} failed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
