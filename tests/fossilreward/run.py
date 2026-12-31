#!/usr/bin/env python3
"""Unchosen Mt. Moon fossil reward test: EarthBrown, with saves from builds that
predate the reward and stock FireRed 1.1 as the Old Amber control.

    make compare_firered_rev1
    make earthbrown
    python tests/fossilreward/run.py

Each job is one mGBA process. A job that continues another starts from the save
that job made, so it is also the reload check. See fossil_reward_test.lua for
which parts are button input and which are fixtures.

The older saves come from stock FireRed 1.1, and from an earlier EarthBrown when
--prechange names its ROM and ELF (without the extension). Build one from a
commit before the reward and copy pokeearthbrown.gba and .elf aside. Without
--prechange, all older saves come from stock.

The test copies the portable mGBA folder into the work directory, because mGBA
reads its autorun script from qt.ini beside the executable and other runs may be
using the original.
"""
import argparse
import importlib.util
import json
import os
import shutil
import struct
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

SYMBOLS = """CB2_Overworld CB2_ContinueSavedGame CB2_EnterFieldFromQuestLog EnterHallOfFame
gMain gSaveBlock1Ptr gSaveBlock2Ptr gObjectEvents gPlayerParty gPlayerPartyCount gPokemonStoragePtr
sLockFieldControls gQuestLogState gSaveCounter gSaveFileStatus sStartMenuCursorPos sStartMenuOrder
ScriptMenu_YesNo ScriptMenu_Multichoice ShowFieldMessage ScriptGiveMon VarSet VarGet SetWarpDestination DoWarp
AddBagItem RemoveBagItem""".split()

CONSTANTS = """ITEM_HELIX_FOSSIL ITEM_DOME_FOSSIL ITEM_OLD_AMBER SPECIES_OMANYTE SPECIES_KABUTO SPECIES_AERODACTYL
SPECIES_MEWTWO FLAG_SYS_GAME_CLEAR FLAG_GOT_FOSSIL_FROM_MT_MOON FLAG_GOT_HELIX_FOSSIL FLAG_GOT_DOME_FOSSIL
FLAG_GOT_OLD_AMBER FLAG_REVIVED_HELIX FLAG_REVIVED_DOME FLAG_REVIVED_AMBER FLAG_EB_GOT_EXCAVATED_FOSSIL
VAR_REPEL_STEP_COUNT VAR_MAP_SCENE_PEWTER_CITY_MUSEUM_1F""".split()

MAPS = {"MT_MOON": "MtMoon_B2F", "PEWTER": "PewterCity", "MUSEUM": "PewterCity_Museum_1F",
        "LAB_ENTRANCE": "CinnabarIsland_PokemonLab_Entrance",
        "LAB_ROOM": "CinnabarIsland_PokemonLab_ExperimentRoom", "HALL_OF_FAME": "PokemonLeague_HallOfFame"}


def constants(args):
    """Numeric values, taken from the project's headers by the preprocessor."""
    source = "".join(f'#include "constants/{h}.h"\n' for h in ("items", "species", "flags", "vars"))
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


def map_data():
    """Map ids (group | num << 8) and their collision rows."""
    groups = json.loads((REPO / "data/maps/map_groups.json").read_text())
    ids = {folder: group | number << 8 for group, key in enumerate(groups["group_order"])
           for number, folder in enumerate(groups[key])}
    layouts = {entry.get("id"): entry for entry in
               json.loads((REPO / "data/layouts/layouts.json").read_text())["layouts"]}
    numbers, grids = {}, {}
    for name, folder in MAPS.items():
        data = json.loads((REPO / "data/maps" / folder / "map.json").read_text())
        layout = layouts[data["layout"]]
        blocks = (REPO / layout["blockdata_filepath"]).read_bytes()
        width = layout["width"]
        cells = ["#" if (value >> 10) & 3 or value >> 12 == 1 else "."
                 for (value,) in struct.iter_unpack("<H", blocks)]
        numbers[name] = ids[folder]
        grids[ids[folder]] = ["".join(cells[y * width:(y + 1) * width]) for y in range(layout["height"])]
    return numbers, grids


def symbols(args, rom):
    """The symbols the script calls, and the address of every dialogue line."""
    listing = subprocess.run([roamer.tool(args, "nm"), f"{rom}.elf"], check=True, capture_output=True, text=True).stdout
    found, texts = {}, {}
    for parts in (line.split() for line in listing.splitlines()):
        if len(parts) != 3:
            continue
        address, name = int(parts[0], 16), parts[2]
        if name in SYMBOLS:
            found[name] = address
        if name.startswith(("PewterCity_Museum_1F_Text_", "CinnabarIsland_PokemonLab_ExperimentRoom_Text_")):
            texts[address] = name
    missing = set(SYMBOLS) - set(found)
    if missing:
        sys.exit(f"{rom}.elf is missing symbols: {sorted(missing)}")
    return found, texts


def run_job(args, mgba, rom, folder, config, save):
    """One mGBA process. save is the .sav to continue, or None for a new game."""
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    if save and not save.exists():
        raise RuntimeError(f"no save to continue: {save}")
    path = Path(shutil.copy(f"{rom}.gba", folder / "game.gba"))
    if save:
        shutil.copy(save, path.with_suffix(".sav"))
    log, script = folder / "run.log", folder / "autorun.lua"
    config = dict(config, log=str(log), dir=folder.as_posix())
    script.write_text("local CFG = " + tickets.lua(config) + "\n"
                      + (HERE / "fossil_reward_test.lua").read_text(encoding="utf-8"), encoding="utf-8")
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


def jobs(prechange):
    """name: (build, phase, job whose save to continue, options)"""
    table = {}
    for choice in ("helix", "dome"):
        options = {"choice": choice, "amber": False}
        previous = None
        for phase in ("choice", "locked", "full", "claim", "revive", "after"):
            name = f"{choice}-{phase}"
            table[name] = ("earthbrown", phase, previous, options)
            previous = name
        # Saves from before the reward. One has also revived Old Amber, which
        # makes the retail lab say it has nothing left to revive.
        for label, build, amber in (("old", "prechange" if prechange else "stock", False),
                                    ("oldamber", "stock", True)):
            options = {"choice": choice, "amber": amber}
            table[f"{choice}-{label}"] = (build, "old", None, options)
            table[f"{choice}-{label}-upgrade"] = ("earthbrown", "upgrade", f"{choice}-{label}", options)
            table[f"{choice}-{label}-after"] = ("earthbrown", "after", f"{choice}-{label}-upgrade", options)
    table["nochoice"] = ("earthbrown", "nochoice", None, {"choice": "helix", "amber": False})
    table["amber-stock"] = ("stock", "amber", None, {"choice": "helix", "amber": True})
    table["amber"] = ("earthbrown", "amber", None, {"choice": "helix", "amber": True})
    return table


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--mgba", default=r"C:\mGBA-0.11.0\mGBA.exe")
    parser.add_argument("--msys", default=r"C:\msys64")
    parser.add_argument("--stock", default=str(REPO / "pokefirered_rev1"))
    parser.add_argument("--earthbrown", default=str(REPO / "pokeearthbrown"))
    parser.add_argument("--prechange", help="an EarthBrown ROM and ELF from before the reward")
    parser.add_argument("--workdir", default=str(REPO / "build" / "fossilreward-test"),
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
    numbers, grids = map_data()
    stub = list(roamer.build_stub(args, work))
    roms = {"stock": args.stock, "earthbrown": args.earthbrown, "prechange": args.prechange}
    syms, results = {}, {}
    table = jobs(args.prechange)
    failed, checks, run = 0, 0, args.jobs or list(table)
    for name in run:
        build, phase, source, options = table[name]
        started = time.time()
        try:
            if build not in syms:
                scratch.preflight("fossilreward", [roms[build]],
                                  (HERE / "fossil_reward_test.lua").read_text(encoding="utf-8"), stub)
                syms[build] = symbols(args, roms[build])
            config = {"phase": phase, "opts": options, "sym": syms[build][0], "text": syms[build][1],
                      "const": const, "map": numbers, "grid": grids, "stub": stub}
            save = work / source / "game.sav" if source else None
            results[name] = run_job(args, mgba, roms[build], work / name, config, save)
            checks += int(results[name]["checks"])
            verdict = (f"PASS  {results[name]['checks']:>3} checks  {results[name]['record']}"
                       f"  bag(helix,dome,amber)={results[name]['fossils']}"
                       f"  mons(omanyte,kabuto,aerodactyl)={results[name]['revived']}")
        except (RuntimeError, OSError, ValueError, KeyError) as error:
            failed += 1
            verdict = f"FAIL: {error}"
        print(f"{name:<24} {build:<10} {time.time() - started:4.0f}s  {verdict}", flush=True)

    print(f"{len(run)} jobs, {checks} checks in the passing jobs, {failed} failed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
