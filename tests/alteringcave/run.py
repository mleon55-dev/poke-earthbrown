#!/usr/bin/env python3
"""Altering Cave encounter test: EarthBrown against stock FireRed 1.0 and 1.1
and against the EarthBrown build from before the change.

Builds needed:
  make compare_firered
  make compare_firered_rev1
  make earthbrown
and, for "prechange", pokeearthbrown.gba and .elf built from the commit before
the change, copied to build/alteringcave-test/prechange/ (or give --prechange).

Each ROM and its ELF are copied into the work folder when the run starts, and
every job uses that pair. All saves are made by the test itself and are
disposable. Expected species and levels come from wild_encounters.json, not from
any ROM.

Encounters come from walking with button input. The one thing controlled is the
0-99 land slot roll; the "natural" job controls nothing.

mGBA reads its autorun script from qt.ini beside the executable, so this copies
the portable folder into the work folder and runs that copy.
"""
import argparse
import json
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
sys.path.insert(0, str(HERE.parent / "roamer"))
from run import autorun_entry, build_stub, read_log, tool  # noqa: E402

SYMBOLS = """CB2_Overworld CB2_ContinueSavedGame CB2_EnterFieldFromQuestLog BattleMainCB2 gMain gSaveBlock1Ptr
gSaveCounter gSaveFileStatus sLockFieldControls gQuestLogState sStartMenuCursorPos sStartMenuOrder gPlayerAvatar
gPlayerParty gPlayerPartyCount gBattleMons gActionSelectionCursor ZeroPlayerPartyMons ScriptGiveMon SetMonMoveSlot
GetMonData3 SetWarpDestination DoWarp AddBagItem VarGet FlagSet ScriptContext_SetupScript
MysteryEventScript_AlteringCave GetSpeciesPokedexAreaMarkers ChooseWildMonIndex_Land""".split()

MAPS = {"CAVE": "SixIsland_AlteringCave", "OUTCAST": "SixIsland_OutcastIsland",
        "PATTERN_BUSH": "SixIsland_PatternBush"}
WEIGHTS = (20, 20, 10, 10, 10, 10, 5, 5, 4, 4, 1, 1)
# The table each Mystery Event step selects, in order (table 0 is Zubat).
CAVE_SPECIES = ("ZUBAT", "MAREEP", "PINECO", "HOUNDOUR", "TEDDIURSA", "AIPOM", "SHUCKLE", "STANTLER", "SMEARGLE")
SELECTED = 3  # Houndour: how many times the Mystery Event script is run
CATCH_SLOT = 8  # Smeargle in EarthBrown's table


def text(path):
    return (REPO / path).read_text(encoding="utf-8")


def species_ids():
    return {name: int(value) for name, value in
            re.findall(r"#define SPECIES_(\w+)\s+(\d+)\b", text("include/constants/species.h"))}


def flag_value(name):
    flags = text("include/constants/flags.h")
    base = int(re.search(r"#define SYS_FLAGS\s.*// (0x[0-9A-Fa-f]+)", flags).group(1), 16)
    return base + int(re.search(rf"#define {name}\s+\(SYS_FLAGS \+ (0x[0-9A-Fa-f]+)\)", flags).group(1), 16)


def map_ids():
    groups = json.loads(text("data/maps/map_groups.json"))
    ids = {folder: group | number << 8 for group, key in enumerate(groups["group_order"])
           for number, folder in enumerate(groups[key])}
    return {name: ids[folder] for name, folder in MAPS.items()}


def tables():
    """[(species id, level)] per land slot: the retail cave tables in selection
    order, EarthBrown's cave table and the nearby control map."""
    group = json.loads(text("src/data/wild_encounters.json"))["wild_encounter_groups"][0]
    ids = species_ids()

    def slots(mons):
        assert all(mon["min_level"] == mon["max_level"] for mon in mons)
        return [(ids[mon["species"].removeprefix("SPECIES_")], mon["min_level"]) for mon in mons]

    firered = [e for e in group["encounters"] if e["base_label"].endswith("_FireRed")]
    cave = [e for e in firered if e["map"] == "MAP_SIX_ISLAND_ALTERING_CAVE"]
    bush = next(e for e in firered if e["map"] == "MAP_SIX_ISLAND_PATTERN_BUSH")
    bush_mons = bush["land_mons"]["mons"]
    return ([slots(e["land_mons"]["mons"]) for e in cave], slots(cave[0]["earthbrown_land_mons"]["mons"]),
            [(ids[m["species"].removeprefix("SPECIES_")], m["min_level"], m["max_level"]) for m in bush_mons])


def symbols(args, elf):
    listing = subprocess.run([tool(args, "nm"), str(elf)], check=True, capture_output=True, text=True).stdout
    found = {p[2]: int(p[0], 16) for p in (line.split() for line in listing.splitlines())
             if len(p) == 3 and p[2] in SYMBOLS}
    missing = set(SYMBOLS) - set(found)
    if missing:
        sys.exit(f"{elf} is missing symbols: {sorted(missing)}")
    return found


def roll_address(args, elf, function):
    """The instruction after Random() in ChooseWildMonIndex_Land, where r0 holds
    the value about to be reduced modulo 100."""
    listing = subprocess.run([tool(args, "objdump"), "-d", f"--start-address={function}",
                              f"--stop-address={function + 0x20}", str(elf)],
                             check=True, capture_output=True, text=True).stdout
    found = re.findall(r"^\s*([0-9a-f]+):.*\bmovs\s+r1, #100\b", listing, re.M)
    if len(found) != 1:
        sys.exit(f"{elf}: cannot find the slot roll in ChooseWildMonIndex_Land")
    return int(found[0], 16)


def snapshot(args, work, name, source):
    """Copy a ROM and its ELF together and check that the two belong together."""
    folder = work / "snapshot" / name
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    rom = Path(shutil.copy(f"{source}.gba", folder / "game.gba"))
    elf = Path(shutil.copy(f"{source}.elf", folder / "game.elf"))
    code = folder / "text.bin"
    subprocess.run([tool(args, "objcopy"), "-O", "binary", "-j", ".text", str(elf), str(code)], check=True)
    # gbafix rewrites the header, so compare from past it.
    if rom.read_bytes()[0x200:code.stat().st_size] != code.read_bytes()[0x200:]:
        sys.exit(f"{source}.gba does not match {source}.elf")
    sym = symbols(args, elf)
    return {"rom": rom, "sym": sym, "roll": roll_address(args, elf, sym["ChooseWildMonIndex_Land"])}


def lua(value):
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, int):
        return str(value)
    if isinstance(value, str):
        return json.dumps(value)  # ASCII names and paths
    if isinstance(value, dict):
        return "{" + ",".join(f"[{lua(k)}]={lua(v)}" for k, v in value.items()) + "}"
    return "{" + ",".join(lua(v) for v in value) + "}"


def run_job(args, work, build, folder, config, save):
    """One mGBA process. save is the .sav to continue, or None for a new game."""
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    if save and not save.exists():
        raise RuntimeError(f"no save to continue: {save}")
    path = Path(shutil.copy(build["rom"], folder / "game.gba"))
    if save:
        shutil.copy(save, path.with_suffix(".sav"))
    log, script = folder / "run.log", work / "autorun.lua"
    config = dict(config, log=str(log), dir=folder.as_posix(), sym=build["sym"], rollAddress=build["roll"])
    script.write_text("local CFG = " + lua(config) + "\n" + (HERE / "altering_cave_test.lua").read_text())
    (Path(args.mgba).parent / "qt.ini").write_text(autorun_entry(script))
    command = [args.mgba]
    for option in ("videoSync=0", "audioSync=0", "mute=1", "fpsTarget=2400"):
        command += ["-C", option]
    process = subprocess.Popen(command + [str(path)])
    try:
        deadline = time.time() + args.timeout
        while time.time() < deadline and process.poll() is None and "done" not in read_log(log):
            time.sleep(0.5)
    finally:
        if process.poll() is None:
            process.kill()  # only the mGBA process started here
            process.wait()
    result = read_log(log)
    if "error" in result or "done" not in result:
        reason = result.get("error") or ("script ran but did not finish" if result else "script never ran")
        raise RuntimeError(f"{reason} (see {log})")
    return result


def jobs():
    """name: (build, phase, save to continue, options)"""
    table = {
        "make-stock11": ("stock11", "make", None, {}),
        "make-prechange": ("prechange", "make", None, {}),
        "select-stock11": ("stock11", "select", "make-stock11", {"times": SELECTED}),
        # Default selection, saved by an unchanged game.
        "default-stock10": ("stock10", "cave", "make-stock11", {}),
        "default-stock11": ("stock11", "cave", "make-stock11", {}),
        "default-prechange": ("prechange", "cave", "make-prechange", {}),
        "default-earthbrown": ("earthbrown", "cave", "make-stock11", {}),
        "default-pre-on-eb": ("earthbrown", "cave", "make-prechange", {}),
        "natural-earthbrown": ("earthbrown", "natural", "make-stock11",
                               {"species": [species_ids()[n] for n in CAVE_SPECIES], "limit": 600}),
        # A save that already holds a selection.
        "selected-stock11": ("stock11", "cave", "select-stock11", {}),
        "selected-prechange": ("prechange", "cave", "select-stock11", {}),
        "selected-earthbrown": ("earthbrown", "cave", "select-stock11", {"catch": CATCH_SLOT, "save": True}),
        "reload-earthbrown": ("earthbrown", "cave", "selected-earthbrown", {}),
        "reload-stock11": ("stock11", "cave", "selected-earthbrown", {}),
        "fresh-earthbrown": ("earthbrown", "cave", None, {"new": True}),
    }
    for build in ("stock10", "stock11", "prechange", "earthbrown"):
        source = "make-prechange" if build == "prechange" else "make-stock11"
        table[f"nearby-{build}"] = (build, "nearby", source, {})
    for build in ("stock11", "earthbrown"):
        table[f"gate-nosurf-{build}"] = (build, "gate", None, {"surf": False})
        table[f"gate-surf-{build}"] = (build, "gate", None, {"surf": True})
    return table


def judge(name, build, phase, source, options, result, ids, expected):
    retail, earthbrown, bush = expected
    wanted, problems = {}, []
    if source:
        wanted["load_status"] = "1"
    selected = SELECTED if (source or "").startswith("select") else 0

    if phase == "make":
        wanted.update(selection="0", saved="1", saved_selection="0")
    elif phase == "select":
        wanted.update(selection_before="0", selection=str(SELECTED), saved="1", saved_selection=str(SELECTED))
    elif phase in ("cave", "nearby"):
        wanted["weights"] = ",".join(map(str, WEIGHTS))
        if phase == "cave":
            table = earthbrown if build == "earthbrown" else retail[selected]
            wanted.update({f"slot_{i}": f"{s}:{level}" for i, (s, level) in enumerate(table)})
            wanted.update(selection=str(selected), selection_after=str(selected))
            present = {s for s, _ in table}
            wanted.update({f"dex_{ids[n]}": str(int(ids[n] in present)) for n in CAVE_SPECIES[1:]})
            if options.get("catch") is not None:
                s, level = earthbrown[CATCH_SLOT]
                wanted.update(party_count="1", caught_wild=f"{s}:{level}", party_count_after="2",
                              saved="1", saved_selection=str(selected))
                if not result.get("caught", "").startswith(f"{s}:{level}:"):
                    problems.append(f"caught {result.get('caught')}")
        else:
            for i, (s, low, high) in enumerate(bush):
                got = result.get(f"slot_{i}", "0:0").split(":")
                if int(got[0]) != s or not low <= int(got[1]) <= high:
                    problems.append(f"slot_{i} {':'.join(got)}, wanted {s}:{low}-{high}")
    elif phase == "natural":
        wanted["missing"] = "0"
        legal = {f"{s}:{level}" for s, level in earthbrown}
        stray = set(result.get("pairs", "").split()) - legal
        if stray:
            problems.append(f"encounters outside the table: {sorted(stray)}")
    elif options["surf"]:
        wanted.update(walk_into_water="7,25 surfing:false", after_a="surfing:true",
                      back_ashore="7,22 surfing:false", entered="cave 18,22")
    else:
        wanted.update(walk_into_water="7,25 surfing:false", after_a="surfing:false")

    problems += [f"{key} is {result.get(key)!r}, wanted {value!r}" for key, value in wanted.items()
                 if result.get(key) != value]
    return problems


def summary(phase, result, names):
    def mon(value):
        species, level = value.split(":")[:2]
        return f"{names.get(int(species), species)} L{level}"

    lines = []
    if "slot_0" in result:
        lines.append("    slots " + ", ".join(f"{i}={mon(result[f'slot_{i}'])}" for i in range(12)
                                             if f"slot_{i}" in result))
    for key in ("weights", "selection", "selection_after", "caught", "party_second", "walk_into_water", "after_a",
                "on_water", "back_ashore", "entered"):
        if key in result:
            value = result[key]
            if key in ("caught", "party_second"):
                value = f"{mon(value)} personality {value.split(':')[2]}"
            lines.append(f"    {key}: {value}")
    if phase == "natural" and "counts" in result:
        counts = [c.split(":") for c in result["counts"].split()]
        lines.append(f"    {result['encounters']} uncontrolled encounters: "
                     + ", ".join(f"{names[int(s)]} {n}" for s, n in sorted(counts, key=lambda c: -int(c[1]))))
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--mgba", default=r"C:\mGBA-0.11.0\mGBA.exe")
    parser.add_argument("--msys", default=r"C:\msys64")
    parser.add_argument("--workdir", default=str(REPO / "build" / "alteringcave-test"),
                        help="must be outside %%TEMP%%, or mGBA stops on a warning dialog")
    parser.add_argument("--stock10", default=str(REPO / "pokefirered"), help="ROM path without extension")
    parser.add_argument("--stock11", default=str(REPO / "pokefirered_rev1"))
    parser.add_argument("--earthbrown", default=str(REPO / "pokeearthbrown"))
    parser.add_argument("--prechange", default=str(REPO / "build" / "alteringcave-test" / "prechange" / "pokeearthbrown"))
    parser.add_argument("--jobs", nargs="+", help="default: all. A job needs the save of the job it continues.")
    parser.add_argument("--timeout", type=int, default=900, help="seconds per mGBA run")
    args = parser.parse_args()

    work = Path(args.workdir).resolve()
    work.mkdir(parents=True, exist_ok=True)
    private = work / "mgba"
    if not private.exists():
        shutil.copytree(Path(args.mgba).parent, private)
    args.mgba = str(private / Path(args.mgba).name)

    ids = species_ids()
    names = {number: name.title() for name, number in ids.items()}
    expected = tables()
    config = {"stub": list(build_stub(args, work)), "map": map_ids(),
              "slotRolls": [sum(WEIGHTS[:i]) for i in range(12)],
              "dexSpecies": [ids[n] for n in CAVE_SPECIES[1:]],
              "sixIslandFlag": flag_value("FLAG_WORLD_MAP_SIX_ISLAND"), "badgeFlag": flag_value("FLAG_BADGE05_GET")}

    table = jobs()
    chosen = args.jobs or list(table)
    builds = {name: snapshot(args, work, name, getattr(args, name))
              for name in sorted({table[job][0] for job in chosen})}

    failed = 0
    for job in chosen:
        build, phase, source, options = table[job]
        started = time.time()
        result = {}
        try:
            save = work / source / "game.sav" if source else None
            result = run_job(args, work, builds[build], work / job, dict(config, phase=phase, opts=options), save)
            problems = judge(job, build, phase, source, options, result, ids, expected)
            if source == "selected-earthbrown":
                # Same species, level and personality as the catch, after a reload.
                caught = read_log(work / source / "run.log").get("caught")
                if not caught or result.get("party_count") != "2" or result.get("party_second") != caught:
                    problems.append(f"caught {caught}, reloaded {result.get('party_second')}")
        except (RuntimeError, OSError, ValueError, KeyError) as error:
            problems = [str(error)]
        failed += bool(problems)
        verdict = "FAIL: " + "; ".join(problems[:4]) if problems else "PASS"
        print(f"{job:<22} {build:<10} {time.time() - started:5.0f}s  {verdict}", flush=True)
        print(summary(phase, result, names), flush=True)
    sys.exit(f"{failed} job(s) failed" if failed else 0)


if __name__ == "__main__":
    main()
