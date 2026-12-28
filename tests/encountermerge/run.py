#!/usr/bin/env python3
"""Wild encounter merge test: EarthBrown against stock FireRed 1.1.

Builds needed:
  make compare_firered_rev1
  make earthbrown

On every map a merge batch has edited, each of the 12 land slots is met by
walking in the grass of a new game, in both ROMs. The one thing controlled is
the 0-99 land slot roll. Expected results are the retail FireRed table from
wild_encounters.json for stock, and that table with INTENDED applied for
EarthBrown, so a mistake in EarthBrown's data does not become the expectation.

The harness places the player on the grass with a warp and marks trainers
defeated. It does not play up to the map; from the map layouts it only checks
that the grass row can be walked to from an entrance with the listed field moves.

mGBA reads its autorun script from qt.ini beside the executable, so this copies
the portable folder into the work folder and runs that copy.
"""
import argparse
import importlib.util
import json
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


roamer = load("roamer_run", HERE.parent / "roamer" / "run.py")
sys.modules["run"] = roamer  # alteringcave imports the roamer runner as "run"
cave = load("alteringcave_run", HERE.parent / "alteringcave" / "run.py")
audit = load("encounteraudit_run", HERE.parent / "encounteraudit" / "run.py")

SYMBOLS = """CB2_Overworld BattleMainCB2 gMain gSaveBlock1Ptr sLockFieldControls gQuestLogState gPlayerParty
gBattleMons gActionSelectionCursor ZeroPlayerPartyMons ScriptGiveMon SetMonMoveSlot SetWarpDestination DoWarp
ChooseWildMonIndex_Land""".split()

WEIGHTS = (20, 20, 10, 10, 10, 10, 5, 5, 4, 4, 1, 1)
# map: (folder, grass row y, left x, right x, entrance, field moves needed from it)
MAPS = {
    "MAP_ROUTE4": ("Route4", 15, 77, 84, 1, set()),        # Mt. Moon exit
    "MAP_ROUTE7": ("Route7", 4, 11, 18, "left", set()),    # from Celadon
    "MAP_ROUTE8": ("Route8", 12, 36, 45, 0, {"cut"}),      # Underground Path
    "MAP_ROUTE24": ("Route24", 27, 3, 5, "down", set()),   # from Cerulean
    "MAP_ROUTE25": ("Route25", 4, 1, 8, "left", set()),    # from Route 24
}
# The merge: map -> slot -> (species, level). Every other slot stays retail.
INTENDED = {
    "MAP_ROUTE4": {3: ("SANDSHREW", 10), 9: ("SANDSHREW", 8)},
    "MAP_ROUTE7": {3: ("VULPIX", 18)},
    "MAP_ROUTE8": {4: ("VULPIX", 18)},
    "MAP_ROUTE24": {4: ("BELLSPROUT", 13)},
    "MAP_ROUTE25": {4: ("BELLSPROUT", 13), 7: ("BELLSPROUT", 12)},
}
# Species that must still be met on an edited map.
RETAINED = {"MAP_ROUTE4": "EKANS", "MAP_ROUTE7": "GROWLITHE", "MAP_ROUTE8": "GROWLITHE",
            "MAP_ROUTE24": "ODDISH", "MAP_ROUTE25": "ODDISH"}


def species_ids():
    return cave.species_ids()


def map_ids():
    groups = json.loads((REPO / "data/maps/map_groups.json").read_text(encoding="utf-8"))
    ids = {folder: group | number << 8 for group, key in enumerate(groups["group_order"])
           for number, folder in enumerate(groups[key])}
    return {name: ids[spec[0]] for name, spec in MAPS.items()}


def expected():
    """{build: {map: [(species, level)]}} for the 12 land slots."""
    retail = audit.json_slots(audit.load_tables(), "FireRed")
    stock, earthbrown = {}, {}
    for name in MAPS:
        slots = retail[name, "land_mons"][1]
        assert all(low == high for low, high, _ in slots), name
        stock[name] = [(species, level) for level, _, species in slots]
        earthbrown[name] = [INTENDED[name].get(i, mon) for i, mon in enumerate(stock[name])]
    return {"stock11": stock, "earthbrown": earthbrown}


def check_access():
    world = audit.World()
    for name, (_, y, left, right, entrance, moves) in MAPS.items():
        row = {(x, y) for x in range(left, right + 1)}
        assert row <= set(world.encounter_tiles(name, "Walk")), f"{name}: the row is not all grass"
        assert row <= world.reachable(name, entrance, moves), f"{name}: the row cannot be walked to"
        if moves:
            assert not row <= world.reachable(name, entrance, set()), f"{name}: {moves} is not needed"
        print(f"access {name}: grass row reachable from entrance {entrance!r}, "
              f"field moves: {', '.join(sorted(moves)) or 'none'}")


def symbols(args, elf):
    listing = subprocess.run([cave.tool(args, "nm"), str(elf)], check=True, capture_output=True, text=True).stdout
    found = {p[2]: int(p[0], 16) for p in (line.split() for line in listing.splitlines())
             if len(p) == 3 and p[2] in SYMBOLS}
    missing = set(SYMBOLS) - set(found)
    if missing:
        sys.exit(f"{elf} is missing symbols: {sorted(missing)}")
    return found


def snapshot(args, work, name, source):
    """Copy a ROM and its ELF together and check that the two belong together."""
    folder = work / "snapshot" / name
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    rom = Path(shutil.copy(f"{source}.gba", folder / "game.gba"))
    elf = Path(shutil.copy(f"{source}.elf", folder / "game.elf"))
    code = folder / "text.bin"
    subprocess.run([cave.tool(args, "objcopy"), "-O", "binary", "-j", ".text", str(elf), str(code)], check=True)
    # gbafix rewrites the header, so compare from past it.
    if rom.read_bytes()[0x200:code.stat().st_size] != code.read_bytes()[0x200:]:
        sys.exit(f"{source}.gba does not match {source}.elf")
    sym = symbols(args, elf)
    return {"rom": rom, "sym": sym, "roll": cave.roll_address(args, elf, sym["ChooseWildMonIndex_Land"])}


def run_job(args, work, build, folder, config):
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    path = Path(shutil.copy(build["rom"], folder / "game.gba"))
    log, script = folder / "run.log", work / "autorun.lua"
    config = dict(config, log=str(log), dir=folder.as_posix(), sym=build["sym"], rollAddress=build["roll"])
    script.write_text("local CFG = " + cave.lua(config) + "\n"
                      + (HERE / "encounter_merge_test.lua").read_text(encoding="utf-8"), encoding="utf-8")
    (Path(args.mgba).parent / "qt.ini").write_text(roamer.autorun_entry(script))
    command = [args.mgba]
    for option in ("videoSync=0", "audioSync=0", "mute=1", "fpsTarget=2400"):
        command += ["-C", option]
    process = subprocess.Popen(command + [str(path)])
    try:
        deadline = time.time() + args.timeout
        while time.time() < deadline and process.poll() is None and "done" not in roamer.read_log(log):
            time.sleep(0.5)
    finally:
        if process.poll() is None:
            process.kill()  # only the mGBA process started here
            process.wait()
    result = roamer.read_log(log)
    if "error" in result or "done" not in result:
        reason = result.get("error") or ("script ran but did not finish" if result else "script never ran")
        raise RuntimeError(f"{reason} (see {log})")
    return result


def judge(build, result, tables, ids, names):
    problems = []
    if result.get("weights") != ",".join(map(str, WEIGHTS)):
        problems.append(f"slot weights {result.get('weights')}")
    for name, slots in tables[build].items():
        folder = MAPS[name][0]
        got = [tuple(int(v) for v in result.get(f"{folder}_{i}", "0:0").split(":")) for i in range(12)]
        wanted = [(ids[species], level) for species, level in slots]
        problems += [f"{folder} slot {i}: met {names.get(g[0], g[0])} L{g[1]}, wanted {names[w[0]]} L{w[1]}"
                     for i, (g, w) in enumerate(zip(got, wanted)) if g != w]

        # The share each species gets, from what was met and the measured weights.
        share = {}
        for (species, level), weight in zip(got, WEIGHTS):
            total, levels = share.get(species, (0, []))
            share[species] = (total + weight, levels + [level])
        parts = []
        for species, (total, levels) in sorted(share.items(), key=lambda kv: -kv[1][0]):
            span = str(min(levels)) if min(levels) == max(levels) else f"{min(levels)}-{max(levels)}"
            parts.append(f"{names.get(species, species)} {total}% L{span}")
        print(f"    {folder:<8} " + ", ".join(parts))
        changed = ", ".join(f"{i}={names.get(got[i][0], got[i][0])} L{got[i][1]}" for i in sorted(INTENDED[name]))
        print(f"             edited slots: {changed}")

        new = {ids[species] for species, _ in INTENDED[name].values()}
        if build == "earthbrown" and not (new <= set(share) and ids[RETAINED[name]] in share):
            problems.append(f"{folder}: a new or retained species was never met")
        if build == "stock11" and new & set(share):
            problems.append(f"{folder}: stock met a merged species")
    return problems


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--mgba", default=r"C:\mGBA-0.11.0\mGBA.exe")
    parser.add_argument("--msys", default=r"C:\msys64")
    parser.add_argument("--workdir", default=str(REPO / "build" / "encountermerge-test"),
                        help="must be outside %%TEMP%%, or mGBA stops on a warning dialog")
    parser.add_argument("--stock11", default=str(REPO / "pokefirered_rev1"), help="ROM path without extension")
    parser.add_argument("--earthbrown", default=str(REPO / "pokeearthbrown"))
    parser.add_argument("--timeout", type=int, default=900, help="seconds per mGBA run")
    args = parser.parse_args()

    work = Path(args.workdir).resolve()
    work.mkdir(parents=True, exist_ok=True)
    private = work / "mgba"
    if not private.exists():
        shutil.copytree(Path(args.mgba).parent, private)
    args.mgba = str(private / Path(args.mgba).name)

    check_access()
    ids = species_ids()
    names = {number: name.title() for name, number in ids.items()}
    tables = expected()
    numbers = map_ids()
    maps = [{"name": folder, "id": numbers[name], "x": left, "y": y, "left": left, "right": right,
             "shot": min(INTENDED[name])}
            for name, (folder, y, left, right, _, _) in MAPS.items()]
    config = {"stub": list(roamer.build_stub(args, work)), "maps": maps,
              "slotRolls": [sum(WEIGHTS[:i]) for i in range(12)]}
    builds = {name: snapshot(args, work, name, getattr(args, name)) for name in ("stock11", "earthbrown")}

    failed = 0
    for name, build in builds.items():
        started = time.time()
        print(f"{name}:")
        try:
            result = run_job(args, work, build, work / name, config)
            problems = judge(name, result, tables, ids, names)
        except (RuntimeError, OSError, ValueError, KeyError) as error:
            problems = [str(error)]
        failed += bool(problems)
        verdict = "FAIL: " + "; ".join(problems[:6]) if problems else "PASS"
        print(f"  {name}: {verdict} ({time.time() - started:.0f}s)", flush=True)
    sys.exit(f"{failed} build(s) failed" if failed else 0)


if __name__ == "__main__":
    main()
