#!/usr/bin/env python3
"""Bedroom wall clock test for EarthBrown, in mGBA.

    make compare_firered_rev1
    make earthbrown
    python tests/clock/run.py --prechange <EarthBrown from before the clock>

Each job is one mGBA process. A job that continues another starts from the save
that job made, so it is also the power-cycle check. After each job the .sav is
read back: both rotating slots must hold the expected clock record.

Three kinds of RTC are used. "virtual" jobs rewrite what the game read from the
chip (see clock_test.lua). "none" jobs run a copy of the ROM whose Game Freak
header name is changed, so mGBA gives it no RTC. "real" jobs use mGBA's own RTC
and wait between the two processes.

The "slow", "ahead" and "grain" jobs return a lost chip behind, ahead of, or just
short of the counted time. The "cable", "disconnect" and "wireless" jobs run the
game's own link setup with no partner; see clock_test.lua for what is faked.

--prechange names the ROM and ELF (without the extension) of an EarthBrown built
before the clock. Without it that job is skipped. The test copies the portable
mGBA folder into the work directory, because mGBA reads its autorun script from
qt.ini beside the executable and other runs may be using the original.
"""
import argparse
import datetime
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

SYMBOLS = """CB2_Overworld CB2_ContinueSavedGame CB2_EnterFieldFromQuestLog Task_HandleMenuInput
gMain gTasks gSaveBlock1Ptr gSaveBlock2Ptr gSaveCounter gSaveFileStatus sLockFieldControls gQuestLogState
sStartMenuCursorPos sStartMenuOrder ScriptMenu_YesNo ShowFieldMessage""".split()

CLOCK_SYMBOLS = """CB2_WallClock sClock Task_ClockView Task_ClockSet Task_ClockConfirm gReceivedRemoteLinkPlayers
EarthBrownRtc_Read EarthBrownRtc_Decode EarthBrownRtc_Init EarthBrownClock_GetPeriod
EarthBrownClock_OnContinue EarthBrownClock_IsUsingRtc
EarthBrownClock_Refresh EarthBrownClock_SetTime OpenLink CloseLink LinkRfu_Shutdown sLinkOpen gLink
gWirelessCommType gSpecialVar_0x8004 ScriptContext_SetupScript CableClub_EventScript_TryEnterColosseum
CB2_PrintErrorMessage CreateTask_ListenToWireless""".split()

SIGNATURE, OFFSET_VALID, ON_RTC, CHECK_TIME = 0x4B43, 1, 2, 4
CLOCK_OFFSET, DAY = 0x98, 86400
UNSET_RECORD = (0, 0, 0, 0, 0)
NOON = int((datetime.datetime(2026, 12, 28, 12) - datetime.datetime(2000, 1, 1)).total_seconds())


def bedroom_grid():
    layouts = json.loads((REPO / "data/layouts/layouts.json").read_text())["layouts"]
    layout = next(e for e in layouts if e.get("id") == "LAYOUT_PALLET_TOWN_PLAYERS_HOUSE_2F")
    blocks = (REPO / layout["blockdata_filepath"]).read_bytes()
    width = layout["width"]
    cells = ["#" if (value >> 10) & 3 or value >> 12 == 1 else "." for (value,) in struct.iter_unpack("<H", blocks)]
    return ["".join(cells[y * width:(y + 1) * width]) for y in range(layout["height"])]


def symbols(args, rom, names):
    listing = subprocess.run([roamer.tool(args, "nm"), f"{rom}.elf"], check=True, capture_output=True, text=True).stdout
    found, texts = {}, {}
    for parts in (line.split() for line in listing.splitlines()):
        if len(parts) != 3:
            continue
        address, name = int(parts[0], 16), parts[2]
        if name in names:
            found[name] = address
        if name.startswith("PalletTown_PlayersHouse_2F_Text_"):
            texts[address] = name
    missing = set(names) - set(found)
    if missing:
        sys.exit(f"{rom}.elf is missing symbols: {sorted(missing)}")
    return found, texts


def without_rtc(work, earthbrown):
    """A copy of the ROM that mGBA does not take for a Pokémon hack, which it gives an RTC."""
    data = bytearray(Path(f"{earthbrown}.gba").read_bytes())
    name = b"pokemon red version"
    assert data[0x108:0x108 + len(name)] == name, "Game Freak header name not where expected"
    data[0x108:0x108 + len(name)] = b"clock test, no rtc\0"
    rom = work / "no-rtc"
    rom.with_suffix(".gba").write_bytes(data)
    shutil.copy(f"{earthbrown}.elf", rom.with_suffix(".elf"))
    return str(rom)


def saved_records(path):
    """{save counter: clock record} for the rotating slots present in a .sav."""
    data = path.read_bytes()
    found = {}
    for sector in range(28):
        base = sector * 0x1000
        section, _, signature, counter = struct.unpack_from("<HHII", data, base + 0xFF4)
        if signature == 0x08012025 and section == 0:
            found[counter] = struct.unpack_from("<HHIII", data, base + CLOCK_OFFSET)
    return found


def as_record(text):
    return tuple(int(v) for v in text.split(","))


def clock_text(seconds):
    return f"day{seconds // DAY} {seconds % DAY // 3600:02}:{seconds % DAY // 60 % 60:02}:{seconds % 60:02}"


def measurements(result):
    """The values a job logged for the report. Keys ending in _time are clock times."""
    lines = []
    for key, value in result.items():
        if key.startswith("m_"):
            name = key[2:]
            if name.endswith("_time"):
                name, value = name[:-5], f"{value} ({clock_text(int(value))})"
            lines.append(f"\n{'':<20}{name} = {value}")
    return "".join(lines)


def check_slots(result, save, previous):
    """The newest slot holds this job's record and the other the one before."""
    records = saved_records(save)
    newest = max(records)
    problems = []
    logged = as_record(result["saved"])
    stored = records[newest]
    if newest != int(result["counter"]):
        problems.append(f"newest slot counter {newest}, game's {result['counter']}")
    # The time and reading move on while the save is written and afterwards.
    if stored[:2] != logged[:2] or stored[3] != logged[3] or not 0 <= logged[2] - stored[2] <= 30:
        problems.append(f"newest slot {stored}, record in memory {logged}")
    # A job that saves twice (the Cable Club attendant saves) logs the first one.
    twice = "link_saved" in result
    if previous is not None or twice:
        older = records.get(newest - 1)
        if older is None:
            problems.append(f"no older slot: counters {sorted(records)}")
        elif twice:
            first = as_record(result["link_saved"])
            if older[:2] != first[:2] or older[3] != first[3] or not 0 <= first[2] - older[2] <= 30:
                problems.append(f"older slot {older}, record at the link's save {first}")
        elif older != previous:
            problems.append(f"older slot {older}, previous save wrote {previous}")
    return problems, stored, newest % 2


def jobs(args):
    """name: (rom, phase, job whose save to continue, rtc, options(previous results))"""
    def virtual(**rtc):
        return lambda _: {"rtc": rtc}

    def later(seconds, **extra):
        """A chip that reads `seconds` after the reading in the continued save."""
        def options(source):
            record = source["stored"]
            opts = {"rtc": dict(seconds=record[4] + seconds, **extra), "saved": record[2], "offset": record[3]}
            return opts
        return options

    def at(seconds, **extra):
        return lambda source: {"rtc": dict(seconds=seconds, **extra), "saved": source["stored"][2],
                               "offset": source["stored"][3]}

    def resume(source):
        return {"saved": source["stored"][2]}

    table = {
        "v-fresh": ("earthbrown", "fresh", None, lambda _: {"rtc": {"seconds": NOON}, "new": True}),
        "v-setup": ("earthbrown", "setup", "v-fresh", virtual(seconds=NOON + 600)),
        "v-elapsed": ("earthbrown", "elapsed", "v-setup", later(20 * 60)),
        "v-adjust": ("earthbrown", "adjust", "v-elapsed", later(60)),
        "v-cancel": ("earthbrown", "cancel", "v-adjust", later(60)),
        "v-verify": ("earthbrown", "verify", "v-cancel", later(60)),
        "v-reset": ("earthbrown", "reset", "v-verify", at(5)),
        "v-invalid": ("earthbrown", "invalid", "v-reset", later(500, fault="month")),
        "v-restored": ("earthbrown", "restored", "v-invalid", later(DAY)),
        "v-stopped": ("earthbrown", "stopped", "v-restored", later(0, frozen=True)),
        "v-power": ("earthbrown", "power", "v-stopped", later(60, fault="power")),
        "v-live": ("earthbrown", "live", "v-power", later(60)),
        "v-overwrite": ("earthbrown", "overwrite", "v-live", later(60)),
        "n-set": ("none", "softset", None, lambda _: {"new": True}),
        "n-resume": ("none", "softresume", "n-set", resume),
        "n-verify": ("none", "softverify", "n-resume", resume),
        "r-set": ("earthbrown", "realset", None, lambda _: {"new": True}),
        "r-resume": ("earthbrown", "realresume", "r-set", resume),
        "v-slow": ("earthbrown", "slowrtc", "v-setup", later(60)),
        "v-slow-resume": ("earthbrown", "slowresume", "v-slow", later(60)),
        "v-slow-save": ("earthbrown", "slowsave", "v-setup", later(60)),
        "v-slow-load": ("earthbrown", "slowload", "v-slow-save", later(1, frozen=True)),
        "v-ahead": ("earthbrown", "aheadrtc", "v-setup", later(60)),
        "v-grain": ("earthbrown", "grain", "v-setup", later(60)),
        "v-cable": ("earthbrown", "cable", "v-setup", later(60)),
        "v-disconnect": ("earthbrown", "disconnect", "v-setup", later(60)),
        "v-wireless": ("earthbrown", "wireless", "v-setup", later(60)),
        "stock-before": ("stock", "before", None, lambda _: {"new": True}),
        "stock-upgrade": ("earthbrown", "upgrade", "stock-before", virtual(seconds=NOON)),
    }
    if args.prechange:
        table["old-before"] = ("prechange", "before", None, lambda _: {"new": True})
        table["old-upgrade"] = ("earthbrown", "upgrade", "old-before", virtual(seconds=NOON))
    return table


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
                      + (HERE / "clock_test.lua").read_text(encoding="utf-8"), encoding="utf-8")
    (mgba.parent / "qt.ini").write_text(roamer.autorun_entry(script))
    command = [str(mgba)]
    for option in ("videoSync=0", "audioSync=0", "mute=1", "fpsTarget=2400"):
        command += ["-C", option]
    process = subprocess.Popen(command + [str(path)])
    try:
        deadline = time.time() + args.timeout
        while time.time() < deadline and process.poll() is None:
            result = tickets.read_log(log)
            if "done" in result or "error" in result:
                break
            time.sleep(0.5)
        time.sleep(1)  # let mGBA finish writing the .sav
    finally:
        if process.poll() is None:
            process.kill()  # only the mGBA process started here
            process.wait()
    result = tickets.read_log(log)
    if "error" in result or "done" not in result:
        reason = result.get("error") or ("script ran but did not finish" if result else "script never ran")
        raise RuntimeError(f"{reason} (see {log}){measurements(result)}")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--mgba", default=r"C:\mGBA-0.11.0\mGBA.exe")
    parser.add_argument("--msys", default=r"C:\msys64")
    parser.add_argument("--stock", default=str(REPO / "pokefirered_rev1"))
    parser.add_argument("--earthbrown", default=str(REPO / "pokeearthbrown"))
    parser.add_argument("--prechange", help="an EarthBrown ROM and ELF from before the clock")
    parser.add_argument("--workdir", default=str(REPO / "build" / "clock-test"),
                        help="must be outside %%TEMP%%, or mGBA stops on a warning dialog")
    parser.add_argument("--jobs", nargs="+", help="default: all. A job needs the save of the job it continues.")
    parser.add_argument("--off-seconds", type=int, default=75, help="wait between the two real-RTC jobs")
    parser.add_argument("--timeout", type=int, default=600, help="seconds per mGBA run")
    args = parser.parse_args()

    work = Path(args.workdir).resolve()
    work.mkdir(parents=True, exist_ok=True)
    copy = work / "mgba"
    if not copy.exists():
        shutil.copytree(Path(args.mgba).parent, copy)
    mgba = copy / Path(args.mgba).name

    grid = bedroom_grid()
    stub = list(roamer.build_stub(args, work))
    roms = {"stock": args.stock, "earthbrown": args.earthbrown, "prechange": args.prechange,
            "none": without_rtc(work, args.earthbrown)}
    syms, results = {}, {}
    table = jobs(args)
    failed, checks, run = 0, 0, args.jobs or list(table)
    parities = set()
    for name in run:
        build, phase, source, options = table[name]
        started = time.time()
        try:
            if build not in syms:
                names = SYMBOLS + (CLOCK_SYMBOLS if build in ("earthbrown", "none") else [])
                scratch.preflight("clock", [args.earthbrown if build == "none" else roms[build]],
                                  (HERE / "clock_test.lua").read_text(encoding="utf-8"), stub)
                syms[build] = symbols(args, roms[build], names)
            previous, save = None, None
            if source:
                save = work / source / "game.sav"
                if source not in results:  # an earlier run's job
                    results[source] = tickets.read_log(work / source / "run.log")
                    results[source]["stored"] = saved_records(save)[max(saved_records(save))]
                previous = results[source]["stored"]
                if name == "r-resume":
                    time.sleep(args.off_seconds)
            opts = options(results.get(source))
            config = {"phase": phase, "opts": opts, "sym": syms[build][0], "text": syms[build][1],
                      "grid": grid, "stub": stub, "const": {}}
            result = run_job(args, mgba, roms[build], work / name, config, save)
            problems, detail = [], ""
            if phase not in ("overwrite", "disconnect"):  # these end where nothing can be saved
                problems, result["stored"], slot = check_slots(result, work / name / "game.sav", previous)
                parities.add(slot)
                stored = result["stored"]
                detail = f"slot={slot} flags={stored[1]} time={clock_text(stored[2])}"
                if phase == "before" and stored != UNSET_RECORD:
                    problems.append(f"clock bytes not zero in an older save: {stored}")
            if phase == "realresume":
                before, loaded = results[source]["stored"], as_record(result["loaded"])
                wall = int(result["wall"]) - int(results[source]["wall"])
                elapsed = loaded[2] - before[2]
                detail += f" elapsed={elapsed}s wall={wall}s"
                if loaded[3] != before[3]:
                    problems.append("offset changed across the power cycle")
                if not args.off_seconds <= elapsed or abs(elapsed - wall) > 20:
                    problems.append(f"time advanced {elapsed}s over {wall}s of wall clock")
            if problems:
                raise RuntimeError("; ".join(problems))
            results[name] = result
            checks += int(result["checks"])
            verdict = f"PASS  {result['checks']:>3} checks  {detail}{measurements(result)}"
        except (RuntimeError, OSError, ValueError, KeyError) as error:
            failed += 1
            verdict = f"FAIL: {error}"
        print(f"{name:<14} {build:<10} {time.time() - started:4.0f}s  {verdict}", flush=True)

    print(f"{len(run)} jobs, {checks} checks in the passing jobs, {failed} failed; "
          f"save slots used: {sorted(parities)}")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
