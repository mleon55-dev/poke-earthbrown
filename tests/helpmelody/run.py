#!/usr/bin/env python3
"""Help during the Poke Flute and Jigglypuff melodies.

Both melodies play on the SE2 sound player while their event counts down a
fixed wait. Entering Help stops SE1 and SE2 and freezes the event, so without
the fix the melody is gone and the rest of the wait is silent.

Ported from FireLeaf Definitive's tests/helpmelody (fec479b24) for three builds:

  stock   FireRed 1.1 (make compare_firered_rev1)
  prefix  EarthBrown from before the fix, kept with its .elf
  fixed   EarthBrown with the fix (make earthbrown)

  python tests/helpmelody/run.py --workdir <new folder> --roms \\
      stock=pokefirered_rev1 prefix=<folder>/pokeearthbrown fixed=pokeearthbrown

ROM paths are given without extension, relative to the repository or absolute,
with the .elf beside them. All 39 scenarios run on each build (117 verdicts).

"stock" and "prefix" are expected to lose the melody: a PASS for them means the
fault appeared as expected. Retail plays the menu sound on SE2, so there it also
takes over the player the stopped melody is on. "fixed" must sound on the same
game frames as the run without Help, apart from the note held when Help opened
(the sound engine releases it and resumes at the next note), and the event must
end as it does without Help.

Fixture shortcuts: each run is a new game with no save file. Setup calls game
functions (flags, party, Bag item, warp) and writes the registered item and the
lead Pokemon's sleep status. The unrelated fanfare is started with a direct
PlayFanfare call. Help, the flute and the NPCs are driven with button presses.

replay.py judges an archived run again and runs the negative controls. mGBA is
copied into the work folder, which must be new or empty and outside %TEMP%.
"""
import argparse
import hashlib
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
sys.path.append(str(HERE.parent))
from run import autorun_entry, build_stub, tool  # noqa: E402  (tests/roamer/run.py)
import scratch  # noqa: E402  (tests/scratch.py)

SYMBOLS = """CB2_Overworld gMain gSaveBlock1Ptr gPlayerParty gTasks sLockFieldControls sInHelpSystem sFanfareCounter
gMPlayInfo_BGM gMPlayInfo_SE1 gMPlayInfo_SE2 gMPlayTrack_BGM gMPlayTrack_SE2 gSoundInfo gCgbChans gSongTable
ZeroPlayerPartyMons ScriptGiveMon FlagSet AddBagItem SetWarpDestination DoWarp PlayFanfare""".split()

MAPS = {"pallet": "PalletTown", "pewter": "PewterCity_PokemonCenter_1F", "route12": "Route12"}
BUILDS = ("stock", "prefix", "fixed")  # stock first: the others are checked against it

# name: (scene, plan, open the first-time Help welcome during the melody)
SCENARIOS = {f"{scene}-{plan}": (scene, plan, False)
             for scene in ("jigglypuff", "flute_field", "snorlax")
             for plan in ("none", "once", "start", "long", "late", "tail", "held", "twice", "nav", "after")}
SCENARIOS.update({
    # The first-time welcome only appears if Help was never opened before.
    "jigglypuff-nowarmup": ("jigglypuff", "none", True),
    "flute_field-nowarmup": ("flute_field", "none", True),
    "jigglypuff-intro": ("jigglypuff", "once", True),
    "flute_field-intro": ("flute_field", "once", True),
    "flute_bag-none": ("flute_bag", "none", False),
    "flute_bag-once": ("flute_bag", "once", False),
    "other_fanfare-none": ("other_fanfare", "none", False),
    "other_fanfare-once": ("other_fanfare", "once", False),
    "ordinary": ("ordinary", "none", False),
})
SCENARIOS_PER_BUILD = 39
MELODY_SCENES = ("jigglypuff", "flute_field", "flute_bag", "snorlax")
EVENTS = {"jigglypuff": "released", "snorlax": "battle", "flute_field": "status:0",
          "flute_bag": "status:0", "other_fanfare": "done", "ordinary": "done"}
HELP_ENTRIES = {"none": 0, "twice": 2}  # every other plan opens Help once
# The hold the Lua plan asks for. Opening and closing Help only add frames.
MIN_HELP_FRAMES = {"long": 900}
# Jigglypuff's melody clock without Help, as published by FireLeaf's replay.
PUBLISHED_CLOCKS = {"jigglypuff": 386}

# What each kind of reading looks like in a log.
COUNT, TEXT = r"\d+", r".+"
FRAME_OR_NEVER = r"\d+|never"
SPANS = r"(\d+-\d+(,\d+-\d+)*)?"
PER_ENTRY = r"((-1|\d+)(/(-1|\d+))*)?"  # one number per Help entry


def baseline(scenario):
    """The same ROM's run of the scene without Help."""
    scene, _, intro = SCENARIOS[scenario]
    return f"{scene}-nowarmup" if intro else f"{scene}-none"


def reproduces(label, scenario):
    """Whether this run is one where a build without the fix loses the melody."""
    scene, plan, _ = SCENARIOS[scenario]
    return label != "fixed" and scene in MELODY_SCENES and plan not in ("none", "after")


def symbols(args, rom):
    text = subprocess.run([tool(args, "nm"), str(rom.with_suffix(".elf"))], check=True,
                          capture_output=True, text=True).stdout
    found = {}
    for parts in (line.split() for line in text.splitlines()):
        if len(parts) == 3 and parts[2] in SYMBOLS:
            if parts[2] in found:
                sys.exit(f"{rom}.elf has two symbols named {parts[2]}")
            found[parts[2]] = int(parts[0], 16)
    missing = set(SYMBOLS) - set(found)
    if missing:
        sys.exit(f"{rom}.elf is missing symbols: {sorted(missing)}")
    return found


def map_ids():
    groups = json.loads((REPO / "data/maps/map_groups.json").read_text())
    ids = {}
    for group, name in enumerate(groups["group_order"]):
        for number, folder in enumerate(groups[name]):
            ids[folder] = group + 256 * number
    return {key: ids[folder] for key, folder in MAPS.items()}


def songs():
    text = (REPO / "include/constants/songs.h").read_text()
    return {int(value): name for name, value in re.findall(r"#define\s+((?:MUS|SE)_\w+)\s+(\d+)\b", text)}


def lua_table(mapping):
    return "{" + ",".join(f"[{k!r}]={v!r}" if isinstance(k, int) else f"{k}={v!r}" for k, v in mapping.items()) + "}"


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def parse(text):
    """A log's readings, marked "failed" unless it records one clean finish.

    Lines starting with # are the transition log. Every other line is one
    reading, and no reading may appear twice.
    """
    result, problems = {}, []
    for line in text.splitlines():
        if not line or line.startswith("#"):
            continue
        key, separator, value = line.partition("=")
        if not separator:
            problems.append(f"malformed log line {line!r}")
        elif key in result:
            problems.append(f"duplicate reading {key}")
        else:
            result[key] = value
    if "error" in result:
        result["failed"] = result["error"]
    elif problems:
        result["failed"] = "; ".join(problems)
    elif "done" not in result:
        result["failed"] = "did not finish" if result else "script never ran"
    elif result["done"] != "1" or result.get("started") != "1":
        result["failed"] = "no valid start and finish records"
    return result


def load(log):
    return parse(log.read_text(errors="replace") if log.exists() else "")


def spans(text):
    """Game frames in a list of ranges such as "0-60,90-414"."""
    frames = set()
    for part in filter(None, text.split(",")):
        first, last = map(int, part.split("-"))
        frames.update(range(first, last + 1))
    return frames


def lost_more_than_held_notes(result, reference):
    """Differences from the run without Help that a pause does not explain."""
    heard, wanted = spans(result["melody_sound_frames"]), spans(reference["melody_sound_frames"])
    entries = [int(x) for x in result["help_entry_frames"].split("/") if x]
    missing = sorted(wanted - heard)
    starts = [f for f in missing if f - 1 not in missing]
    problems = []
    if any(min((abs(start - entry) for entry in entries), default=99) > 2 for start in starts):
        problems.append(f"sound missing away from Help: from frames {starts}, Help at {entries}")
    # The longest note is the flute's last one: about 100 frames with its release.
    if len(missing) > 100 * len(entries):
        problems.append(f"{len(missing)} frames of the melody missing")
    if len(heard - wanted) > 2:
        problems.append(f"{len(heard - wanted)} frames sound that are silent without Help")
    return problems


def required(scene, plan="none"):
    """The readings a run must have, and the shape of each."""
    if scene == "ordinary":
        keys = {"event": TEXT, "before_bgm_vol": COUNT, "closed2_se2": TEXT}
        for i in (1, 2, 3):
            keys.update({f"open{i}_bgm": TEXT, f"open{i}_bgm_vol": COUNT, f"closed{i}_bgm": TEXT,
                         f"closed{i}_bgm_vol": COUNT, f"closed{i}_bgm_notes": COUNT})
        return keys
    keys = dict.fromkeys(("help_entries", "blip_frames_se1", "blip_frames_se2", "melody_max_clock",
                          "melody_audible_in_help", "melody_audible_after_help", "end_bgm_vol",
                          "end_locked", "end_help", "event_done_game_frame", "bgm_back_game_frame"), COUNT)
    keys.update(dict.fromkeys(("help_entry_frames", "melody_clock_at_entry", "melody_clock_at_exit"), PER_ENTRY))
    keys.update(dict.fromkeys(("event", "end_bgm", "end_bgm_state"), TEXT))
    keys.update(melody_sound_frames=SPANS, melody_resume_after_close=FRAME_OR_NEVER)
    if plan in MIN_HELP_FRAMES:
        keys["help_frames"] = COUNT
    return keys


def unreadable(result, scene, plan="none"):
    problems = []
    for key, shape in required(scene, plan).items():
        if key not in result:
            problems.append(f"missing reading {key}")
        elif not re.fullmatch(shape, result[key]):
            problems.append(f"malformed reading {key}={result[key]!r}")
    return problems


def per_entry(text):
    return [int(x) for x in text.split("/") if x]


def baseline_problems(label, scene, result, stock):
    """Checks on a melody run without Help that do not rest on its own readings."""
    problems, clock = [], int(result["melody_max_clock"])
    if clock <= 0 or not spans(result["melody_sound_frames"]):
        problems.append("no melody sounded without Help")
    published = PUBLISHED_CLOCKS.get(scene)
    if published and abs(clock - published) > 2:
        problems.append(f"melody_max_clock={clock}, published {published}")
    if label != "stock" and stock is not None:
        if "failed" in stock or unreadable(stock, scene):
            problems.append("stock's run without Help is unusable")
        elif abs(clock - int(stock["melody_max_clock"])) > 2:
            problems.append(f"melody_max_clock={clock} differs from stock's {stock['melody_max_clock']}")
    return problems


def judge(label, scenario, result, reference, stock=None):
    """Problems with one run.

    reference is the same ROM's run without Help, and stock is the stock ROM's
    run of that same scenario without Help, when there is one.
    """
    if "failed" in result:
        return [result["failed"]]
    scene, plan, intro = SCENARIOS[scenario]
    problems = unreadable(result, scene, plan)
    if problems:
        return problems

    def want(key, value):
        if result[key] != str(value):
            problems.append(f"{key}={result[key]} wanted {value}")

    want("event", EVENTS[scene])
    if scene == "ordinary":
        for i in (1, 2, 3):
            want(f"open{i}_bgm_vol", int(result["before_bgm_vol"]) // 2)
            want(f"closed{i}_bgm_vol", result["before_bgm_vol"])
            want(f"closed{i}_bgm", result[f"open{i}_bgm"])
            want(f"closed{i}_bgm_notes", 1)
        # With no melody to protect, every build plays the menu sound on SE2.
        if not result["closed2_se2"].startswith("SE_SELECT:"):
            problems.append(f"closed2_se2={result['closed2_se2']}, wanted SE_SELECT on SE2")
        return problems

    want("end_help", 0)
    if reference is None or "failed" in reference:
        return problems + ["no run without Help to compare with"]
    bad = unreadable(reference, scene)
    if bad:
        return problems + [f"run without Help: {problem}" for problem in bad]
    if plan == "none":
        problems += baseline_problems(label, scene, result, stock)

    entries = HELP_ENTRIES.get(plan, 1)
    want("help_entries", entries)
    if plan in MIN_HELP_FRAMES and int(result["help_frames"]) < MIN_HELP_FRAMES[plan]:
        problems.append(f"help_frames={result['help_frames']} wanted at least {MIN_HELP_FRAMES[plan]}")
    for key in ("help_entry_frames", "melody_clock_at_entry", "melody_clock_at_exit"):
        if len(per_entry(result[key])) != entries:
            problems.append(f"{key}={result[key]!r} wanted {entries} reading(s)")

    # Navigating Help and leaving the first-time welcome make a menu sound.
    # Retail plays it on SE2, over the melody; the fix moves it to SE1.
    menu = plan == "nav" or (intro and plan != "none")
    if not menu:
        want("blip_frames_se1", 0)
        want("blip_frames_se2", 0)
    elif label == "fixed":
        if int(result["blip_frames_se1"]) == 0:
            problems.append("no menu sound on SE1")
        if int(result["blip_frames_se2"]):
            problems.append(f"menu sound on SE2 for {result['blip_frames_se2']} frames")
    else:
        want("blip_frames_se1", 0)
        if int(result["blip_frames_se2"]) == 0:
            problems.append("no menu sound on SE2")

    # While Help is open the melody is silent and its clock stands still.
    want("melody_audible_in_help", 0)
    for entry, after in zip(per_entry(result["melody_clock_at_entry"]), per_entry(result["melody_clock_at_exit"])):
        # -1: the retail menu sound has taken SE2 from the stopped melody.
        expected = -1 if menu and label != "fixed" else entry
        if entry < 0:
            problems.append("no melody on SE2 when Help opened")
        elif after != expected:
            problems.append(f"melody clock at Help exit is {after}, wanted {expected} ({entry} at entry)")

    same = ["event_done_game_frame", "bgm_back_game_frame", "end_bgm", "end_bgm_state", "end_bgm_vol", "end_locked"]
    for key in same:
        # The event, map music and final state never depend on Help.
        got, wanted = result[key], reference[key]
        if key.endswith("game_frame"):
            if abs(int(got) - int(wanted)) > 2:
                problems.append(f"{key}={got}, {wanted} without Help")
        elif got != wanted:
            problems.append(f"{key}={got}, {wanted} without Help")

    opened = plan != "none"
    # Retail loses a melody that Help interrupts. Other fanfares still are lost.
    cut = opened and plan != "after" and (scene == "other_fanfare" or reproduces(label, scenario))
    if cut:
        want("melody_audible_after_help", 0)
        want("melody_resume_after_close", "never")
        if int(result["melody_max_clock"]) >= int(reference["melody_max_clock"]):
            problems.append("expected the melody to be cut short")
    elif scene in MELODY_SCENES:
        # The whole melody plays: same length in engine ticks, notes after Help.
        # After the last note the silent tail may be cut anywhere, so skip that.
        if plan != "after" and abs(int(result["melody_max_clock"]) - int(reference["melody_max_clock"])) > 2:
            problems.append(f"melody_max_clock={result['melody_max_clock']}, "
                            f"{reference['melody_max_clock']} without Help")
        problems += lost_more_than_held_notes(result, reference)
        # A note held at Help open is not restarted, so after the last one
        # starts (tail, held) there may be nothing left to hear.
        if opened and plan not in ("after", "tail", "held") and result["melody_resume_after_close"] == "never":
            problems.append("melody not heard after Help")
    return problems


def run_one(args, work, mgba, label, rom, scenario, stub, sym):
    scene, plan, intro = SCENARIOS[scenario]
    folder = work / label / scenario
    folder.mkdir(parents=True)  # fails rather than reuse a run's evidence
    path = Path(shutil.copy(rom.with_suffix(".gba"), folder))
    log, script = folder / "run.log", folder / "autorun.lua"
    names = songs()
    cfg = (f"local CFG = {{scene='{scene}', plan='{plan}', intro={str(intro).lower()}, "
           f"log=[[{log}]], dir=[[{folder.as_posix()}]], maps={lua_table(map_ids())}, songs={lua_table(names)}, "
           f"song_count={max(names) + 1}, mus_obtain_item={next(k for k, v in names.items() if v == 'MUS_OBTAIN_ITEM')}, "
           f"stub={{{','.join(map(str, stub))}}}, sym={lua_table(sym)}}}\n")
    script.write_text(cfg + (HERE / "helpmelody_test.lua").read_text())
    (mgba.parent / "qt.ini").write_text(autorun_entry(script))
    command = [str(mgba)]
    for option in ("videoSync=0", "audioSync=0", "mute=1", f"fpsTarget={args.fps}"):
        command += ["-C", option]
    process = subprocess.Popen(command + [str(path)])
    try:
        deadline = time.time() + args.timeout
        while time.time() < deadline and process.poll() is None and "done" not in load(log):
            time.sleep(0.5)
    finally:
        if process.poll() is None:
            process.kill()  # only the mGBA process started here
            process.wait(timeout=30)
    path.unlink()  # the ROM is identified by its hash in manifest.json
    return load(log)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--mgba", default=r"C:\mGBA-0.11.0",
                        help="portable mGBA folder; copied into the work folder, never written to")
    parser.add_argument("--msys", default=r"C:\msys64")
    parser.add_argument("--workdir", required=True, help="new or empty, and outside %%TEMP%%")
    parser.add_argument("--roms", nargs="+", required=True,
                        help="label=path without extension; labels: stock, prefix, fixed")
    parser.add_argument("--scenarios", nargs="+", default=list(SCENARIOS), choices=list(SCENARIOS))
    parser.add_argument("--fps", type=int, default=600)
    parser.add_argument("--timeout", type=int, default=240, help="seconds per mGBA run")
    args = parser.parse_args()
    if len(SCENARIOS) != SCENARIOS_PER_BUILD:
        sys.exit(f"the inventory holds {len(SCENARIOS)} scenarios, not {SCENARIOS_PER_BUILD}")

    roms = {}
    for spec in args.roms:
        label, _, name = spec.partition("=")
        if label not in BUILDS or label in roms or not name:
            parser.error(f"unknown or repeated build in {spec}")
        roms[label] = (REPO / name).resolve()
    roms = {label: roms[label] for label in BUILDS if label in roms}

    work = Path(args.workdir).resolve()
    if work.exists() and any(work.iterdir()):
        sys.exit(f"refusing populated work folder {work}")
    work.mkdir(parents=True, exist_ok=True)
    shutil.copytree(args.mgba, work / "mgba")
    mgba = work / "mgba" / "mGBA.exe"
    if not (work / "mgba" / "portable.ini").exists():
        sys.exit(f"{work / 'mgba'} has no portable.ini, so mGBA would not use its own qt.ini")
    stub = build_stub(args, work)
    syms = {label: symbols(args, rom) for label, rom in roms.items()}
    scratch.preflight("helpmelody", [str(rom) for rom in roms.values()],
                      (HERE / "helpmelody_test.lua").read_text(), stub=stub)

    # The baselines a scenario is judged against run with it, and count as verdicts.
    wanted = list(args.scenarios)
    for scenario in list(wanted):
        if SCENARIOS[scenario][0] != "ordinary" and baseline(scenario) not in wanted:
            wanted.append(baseline(scenario))
    wanted.sort(key=lambda s: (SCENARIOS[s][1] != "none", list(SCENARIOS).index(s)))

    manifest = {"scenarios": wanted, "complete": False,
                "roms": {label: {"path": str(rom), "gba_sha256": digest(rom.with_suffix(".gba")),
                                 "elf_sha256": digest(rom.with_suffix(".elf"))} for label, rom in roms.items()},
                "sources": {name: digest(HERE / name) for name in ("helpmelody_test.lua", "run.py")}}
    (work / "manifest.json").write_text(json.dumps(manifest, indent=1))

    failed, reproduced, verdicts, everything = 0, 0, 0, {}
    for label, rom in roms.items():
        results = everything[label] = {}
        for scenario in wanted:
            try:
                result = results[scenario] = run_one(args, work, mgba, label, rom, scenario, stub, syms[label])
            except (OSError, subprocess.SubprocessError) as error:
                result = results[scenario] = {"failed": repr(error)}
            reference = None if SCENARIOS[scenario][0] == "ordinary" else results.get(baseline(scenario))
            stock = everything.get("stock", {}).get(baseline(scenario))
            problems = judge(label, scenario, result, reference, stock)
            verdicts += 1
            failed += bool(problems)
            reproduced += reproduces(label, scenario) and not problems
            keys = ("help_frames", "blip_frames_se1", "blip_frames_se2", "melody_max_clock", "melody_audible",
                    "melody_audible_after_help", "melody_resume_after_close", "melody_clock_at_entry",
                    "melody_clock_at_exit", "bgm_back_game_frame", "event_done_game_frame", "event")
            detail = " ".join(f"{k}={result[k]}" for k in keys if k in result)
            print(f"{label} {scenario}: {'FAIL: ' + '; '.join(problems) if problems else 'PASS'}  {detail}", flush=True)
        (work / f"results-{label}.json").write_text(json.dumps(results, indent=1))

    manifest.update(complete=True, verdicts=verdicts, failed=failed,
                    logs={log.relative_to(work).as_posix(): digest(log) for log in sorted(work.rglob("run.log"))},
                    screenshots={png.relative_to(work).as_posix(): digest(png) for png in sorted(work.rglob("*.png"))})
    (work / "manifest.json").write_text(json.dumps(manifest, indent=1))
    print(f"\n{verdicts} verdicts: {reproduced} expected reproductions of the fault in the builds without "
          f"the fix, {failed} unexpected failure(s)")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
