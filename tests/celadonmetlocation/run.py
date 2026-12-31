#!/usr/bin/env python3
"""Summary-screen meeting location inside and outside the Celadon Department
Store: stock FireRed 1.1 (control) against EarthBrown.

Adapted from poke-fireleaf-definitive commit 49076b83f.

Build first:
  make compare_firered_rev1
  make earthbrown

One disposable save is made by stock 1.1 and every build continues a copy of
it. --prefix adds an EarthBrown build made before the fix, which is expected to
show the stock behaviour.

Every view and reload log is also re-judged with each stored entry removed and
altered in turn, and each must fail naming the phase and key.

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
sys.path.append(str(HERE.parent))
import scratch  # noqa: E402  (tests/scratch.py)
REPO = HERE.parents[1]
sys.path.insert(0, str(HERE.parent / "roamer"))
from run import autorun_entry, build_stub, read_log, tool  # noqa: E402

SYMBOLS = """CB2_Overworld CB2_ContinueSavedGame CB2_EnterFieldFromQuestLog gMain gSaveBlock1Ptr gSaveCounter
gSaveFileStatus sLockFieldControls gQuestLogState sStartMenuCursorPos sStartMenuOrder gPlayerParty
gPlayerPartyCount ZeroPlayerPartyMons ScriptGiveMon SetMonData GetMonData3 SetWarpDestination DoWarp
AddTextPrinterParameterized4 FlagSet""".split()
STUB_GMAIN = 0x030030F0  # hard-coded in tests/roamer/stub.s
MAPS = {"CITY": "CeladonCity", "ROOF_ROOM": "CeladonCity_Condominiums_RoofRoom",
        "F1": "CeladonCity_DepartmentStore_1F", "F5": "CeladonCity_DepartmentStore_5F",
        "ROOF": "CeladonCity_DepartmentStore_Roof", "ELEVATOR": "CeladonCity_DepartmentStore_Elevator"}
OUTSIDE = ("outside", "outsideagain")
INSIDE = ("F1", "F5", "ROOF", "ELEVATOR", "ELEVATORreopen", "F1again")
# What the fixture holds, and the prefixes under which each later phase must log
# all of it again.
STORED = ["count"] + [f"{kind}_{i}" for kind in ("fields", "raw") for i in range(6)]
SNAPSHOTS = {"view": ("before_", "after_"), "reload": ("",)}


def map_ids():
    groups = json.loads((REPO / "data/maps/map_groups.json").read_text())
    ids = {folder: group | number << 8 for group, key in enumerate(groups["group_order"])
           for number, folder in enumerate(groups[key])}
    return {name: ids[folder] for name, folder in MAPS.items()}


def mapsec(name):
    """The value of a map section: its place in the enum, which counts from 0."""
    header = (REPO / "include/constants/region_map_sections.h").read_text()
    body = header[header.index("enum"):header.index("};")]
    return re.findall(r"^\s*(MAPSEC_\w+)\s*(?:=\s*0\s*)?,", body, re.M).index(f"MAPSEC_{name}")


def flag_value(name):
    flags = (REPO / "include/constants/flags.h").read_text(encoding="utf-8")
    base = int(re.search(r"#define SYS_FLAGS\s.*// (0x[0-9A-Fa-f]+)", flags).group(1), 16)
    return base + int(re.search(rf"#define {name}\s+\(SYS_FLAGS \+ (0x[0-9A-Fa-f]+)\)", flags).group(1), 16)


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
    listing = subprocess.run([tool(args, "nm"), str(elf)], check=True, capture_output=True, text=True).stdout
    parsed = [p for p in (line.split() for line in listing.splitlines()) if len(p) == 3]
    sym = {p[2]: int(p[0], 16) for p in parsed if p[2] in SYMBOLS}
    if set(SYMBOLS) - set(sym):
        sys.exit(f"{elf} is missing symbols: {sorted(set(SYMBOLS) - set(sym))}")
    if sym["gMain"] != STUB_GMAIN:
        sys.exit(f"{elf}: gMain moved, so the call stub would not work")
    return {"rom": rom, "sym": sym}


def lua(value):
    if isinstance(value, int):
        return str(value)
    if isinstance(value, str):
        return json.dumps(value)  # ASCII names and paths
    if isinstance(value, dict):
        return "{" + ",".join(f"[{lua(k)}]={lua(v)}" for k, v in value.items()) + "}"
    return "{" + ",".join(lua(v) for v in value) + "}"


def run_job(args, work, build, folder, config, save):
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    path = Path(shutil.copy(build["rom"], folder / "game.gba"))
    if save:
        shutil.copy(save, path.with_suffix(".sav"))
    log, script = folder / "run.log", work / "autorun.lua"
    config = dict(config, log=str(log), dir=folder.as_posix(), sym=build["sym"])
    script.write_text("local CFG = " + lua(config) + "\n" + (HERE / "met_location_test.lua").read_text())
    (Path(args.mgba).parent / "qt.ini").write_text(autorun_entry(script))
    command = [args.mgba]
    for option in ("videoSync=0", "audioSync=0", "mute=1", "fpsTarget=1200"):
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


def fixture_problems(fixture, sections):
    """The fixture must hold every entry, with the values the cases are built on."""
    problems = [f"make: missing {key}" for key in STORED if key not in fixture]
    if problems:
        return problems
    celadon, pallet = sections
    # slot: (met location, met level, OT name is "OTHER")
    wanted = [(celadon, 25, False), (celadon, 25, True), (pallet, 25, False),
              (0xFE, 25, False), (0xFF, 25, False), (celadon, 0, False)]
    if fixture["count"] != "6":
        problems.append(f"make: count {fixture['count']}")
    for i, (location, level, other) in enumerate(wanted):
        got = re.fullmatch(r"loc:(\d+) level:(\d+) game:(\d+) otid:[0-9a-f]{8} otname:([0-9a-f]{16})",
                           fixture[f"fields_{i}"])
        if not got:
            problems.append(f"make: malformed fields_{i}")
        elif (int(got[1]), int(got[2]), int(got[3]), got[4].startswith("c9cec2bfccff")) != (location, level, 4, other):
            problems.append(f"make: unexpected fields_{i}: {fixture[f'fields_{i}']}")
        if not re.fullmatch(r"[0-9a-f]{200}", fixture[f"raw_{i}"]):
            problems.append(f"make: malformed raw_{i}")
    return problems


def stored_problems(result, fixture, phase):
    """Every entry the phase owes must be present and equal the fixture's."""
    problems = []
    for key, prefix in ((key, prefix) for prefix in SNAPSHOTS[phase] for key in STORED):
        if prefix + key not in result:
            problems.append(f"{phase}: missing {prefix}{key}")
        elif key not in fixture:
            problems.append(f"make: missing {key}")
        elif result[prefix + key] != fixture[key]:
            problems.append(f"{phase}: {prefix}{key} differs from the fixture")
    return problems


def tamper_check(result, fixture, phase):
    """Remove and alter each owed entry of a real log. Each must be reported."""
    missed, cases = [], 0
    if stored_problems(result, fixture, phase):
        return ["not run: the untouched log already fails"], 0
    for key, prefix in ((key, prefix) for prefix in SNAPSHOTS[phase] for key in STORED):
        name = prefix + key
        missing = {k: v for k, v in result.items() if k != name}
        last = result[name][-1]
        altered = dict(result, **{name: result[name][:-1] + ("1" if last == "0" else "0")})
        for copy, wanted in ((missing, f"{phase}: missing {name}"),
                             (altered, f"{phase}: {name} differs from the fixture")):
            cases += 1
            if stored_problems(copy, fixture, phase) != [wanted]:
                missed.append(wanted)
    for key in STORED:
        cases += 1
        short = {k: v for k, v in fixture.items() if k != key}
        if f"make: missing {key}" not in stored_problems(result, short, phase):
            missed.append(f"make: missing {key}")
    return missed, cases


def judge(result, fixture, phase, labels, behaviour):
    """behaviour is "stock" (dept. store name inside) or "fixed"."""
    # Stored records first, so that text failures cannot crowd them out.
    problems = stored_problems(result, fixture, phase)
    if result.get("load_status") != "1":
        problems.append(f"load_status {result.get('load_status')}")
    if phase == "view" and result.get("saved") != "1":
        problems.append("view: did not save")
    for label in labels:
        place = "CELADON DEPT." if label not in OUTSIDE and behaviour == "stock" else "CELADON CITY"
        # Mons 2-4 never name Celadon; 0, 1 and 5 name it through three memo forms.
        wanted = [None, None, "PALLET TOWN", "trade", "fateful encounter", None]
        for i, expected in enumerate(wanted):
            got = result.get(f"{label}_memo_{i}", "")
            if i == 0:
                ok = f" {place} " in got and "Met in" in got and "Apparently" not in got
            elif i == 1:
                ok = f" {place} " in got and "Apparently" in got
            elif i == 5:
                ok = place in got and "atched" in got
            else:
                ok = expected in got and "CELADON" not in got
            if not ok:
                problems.append(f"{label} mon {i}: {got!r}")
    return problems


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--mgba", default=r"C:\mGBA-0.11.0\mGBA.exe")
    parser.add_argument("--msys", default=r"C:\msys64")
    parser.add_argument("--workdir", default=str(REPO / "build" / "celadonmetlocation-test"),
                        help="must be outside %%TEMP%%, or mGBA stops on a warning dialog")
    parser.add_argument("--prefix", help="EarthBrown ROM path without extension, built before the fix")
    parser.add_argument("--timeout", type=int, default=900, help="seconds per mGBA run")
    args = parser.parse_args()

    work = Path(args.workdir).resolve()
    work.mkdir(parents=True, exist_ok=True)
    private = work / "mgba"
    if not private.exists():
        shutil.copytree(Path(args.mgba).parent, private)
    args.mgba = str(private / Path(args.mgba).name)
    sections = (mapsec("CELADON_CITY"), mapsec("PALLET_TOWN"))
    config = {"stub": list(build_stub(args, work)), "map": map_ids(), "palletTown": sections[1],
              "partyFlag": flag_value("FLAG_SYS_POKEMON_GET")}

    builds = [("stock11", REPO / "pokefirered_rev1", "stock")]
    if args.prefix:
        builds.append(("prefix", Path(args.prefix).resolve(), "stock"))
    builds.append(("earthbrown", REPO / "pokeearthbrown", "fixed"))
    linked = {name: snapshot(args, work, name, source) for name, source, _ in builds}
    scratch.preflight("celadonmetlocation", [source for _, source, _ in builds],
                      (HERE / "met_location_test.lua").read_text(), config["stub"], {"SCRATCH": 8})

    maker = work / "make"
    made = run_job(args, work, linked["stock11"], maker, dict(config, phase="make"), None)
    if fixture_problems(made, sections):
        sys.exit("fixture: " + "; ".join(fixture_problems(made, sections)))
    print("fixture (made by stock 1.1):")
    for i in range(6):
        print(f"    mon {i}: {made[f'fields_{i}']}")

    passed = total = 0
    for name, _, behaviour in builds:
        folder = work / f"{name}-view"
        # view continues the fixture; reload continues what view saved.
        for phase, source, labels in (("view", maker, OUTSIDE + INSIDE), ("reload", folder, ("reloaded",))):
            total += 1
            started = time.time()
            missed, cases = ["not run"], 0
            try:
                result = run_job(args, work, linked[name], work / f"{name}-{phase}", dict(config, phase=phase),
                                 source / "game.sav")
                problems = judge(result, made, phase, labels, behaviour)
                missed, cases = tamper_check(result, made, phase)
            except (RuntimeError, OSError, KeyError) as error:
                result, problems = {}, [str(error)]
            if missed:
                problems.append("tamper check: " + ", ".join(missed[:4]))
            passed += not problems
            more = f" (+{len(problems) - 4} more)" if len(problems) > 4 else ""
            verdict = "FAIL: " + "; ".join(problems[:4]) + more if problems else "PASS"
            print(f"{name:<10} {phase:<7} expects {behaviour:<5} {time.time() - started:5.0f}s  "
                  f"tamper cases caught {cases - len(missed) if cases else 0}/{cases}  {verdict}", flush=True)
            for label in labels:
                if label in ("outside", "F1", "reloaded"):
                    for i in range(6):
                        print(f"    {label:<8} mon {i}: {result.get(f'{label}_memo_{i}')}")
    print(f"{passed} of {total} jobs passed")
    sys.exit(0 if passed == total else 1)


if __name__ == "__main__":
    main()
