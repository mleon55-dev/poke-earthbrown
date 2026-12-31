#!/usr/bin/env python3
"""Lavender Town trade-back test (Nina), EarthBrown.

    make compare_firered_rev1
    make earthbrown
    python tests/tradeevo/run.py --workdir build/nina-test

The ROMs and mGBA are copied into the work folder before the first job, so a
rebuild or another emulator session cannot change a run under way.

The trade: "trade" reorders the party from the Start menu, trades a Kadabra for
a new Biscuit (OT NINA), declines the trade back and saves into both slots;
"trade-reload" Continues and takes the Kadabra back, which evolves while B is
held; "repeated" is offered the partner she got back, with its new level,
nickname and species. "item" does the same with an Onix holding a Metal Coat.
"blocked" gets five Pokemon back whose evolution is refused. "gates" offers an
Egg, Mail and a fainted lead. "pc" and "pc-reload" cover her partner in the PC,
holding an item and at the Day Care, none of which starts a tantrum.
"older-slot" damages the newest save and loads the one before.

The first incident: "release" frees her partner through the PC, watches her cry
and run out, reads the note in the Bag and comes back twice. "exits" runs the
tantrum from all four sides she can be talked to. "wait", "wait-boundary" and
"wait-final" walk all 5,376 steps by button input across two Continues.
"apology" declines and then says sorry; "replacement" refuses wrong Pokemon,
then catches a Route 8 Meowth and hands it over; "replacement-reload" is offered
that very Pokemon and loses it, the second incident.

Later incidents, on the same save: "tier-N-wait" Continues the Nth wait, reads
the note and saves one step early; "tier-N-return" crosses the boundary with
real door visits, finishes the trade and makes the next incident. N = 2, 3 and
4 (the fourth is capped at the third wait).
"tier-older-slot" damages the second wait's newest save.

"recovered" brings the original partner back instead. "pocket" has a full Key
Items pocket when she leaves. "door-boundary" crosses the first boundary with
door visits. "stock" and "after-stock" have stock FireRed 1.1 save halfway
through the wait. "facilities" uses the stairs, nurse, PC and door with a trade
pending. "old-save" is made by stock FireRed inside the Center, and
"old-save-upgrade" Continues it.

Saves made by earlier EarthBrown builds (fixtures/): "previous*" have a trade
pending with the old woman. "upgrade-*" come from the build before this one:
waiting (and its older slot), returned, a completed trade with a Biscuit whose
OT is MAUDE, and one with a retained replacement Meowth.

The exit when memory is short: "low-memory-first" and "low-memory-second" leave
no free block large enough for the first or second of the old code's two
allocations, "low-memory-short" one four bytes under the workspace,
"low-memory-exact" one that just holds it, and "no-route" walls off the door.
"low-memory-reload" Continues the first. With --prefix, "prefix-low-memory-*"
run the same against an older build and pass only if it hits the allocator
assert.

Button input drives the walking, every conversation, the Start menu, the party
menu, the Bag, the PC, the evolution scene, the wild battles, the nurse and the
saves. Fixtures: a new game, then warps into the Center and into Route 8's
grass; the party is cleared and filled with ScriptGiveMon and ScriptGiveEgg, with
EVs, friendship, markings, status, HP, experience, species, nickname and held
items written by the game's own setters; the National Dex, the "has a Pokemon"
flag, a spare Metal Coat, a Master Ball and the 30 Key Items are given by script
call. By memory writes: party records are swapped, removed (for a partner traded
away), or moved into the Route 5 Day Care or the PC; "exits" rewinds the trade's
tantrum, tier and note between sides; long waits are cut to their last step or
two after the counter has been checked, and the steps, saves and map loads that
end them are real; "wait-boundary" visits at step 5,375 by a warp; the heap is
filled with the game's own Alloc; "no-route" sets one collision bit. No link
partner or hardware is involved.

Each job is one mGBA process, run from a private copy of the portable folder.
The field helpers are those of tests/dojohint/dojo_hint_test.lua.
"""
import argparse
import importlib.util
import json
import re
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

spec = importlib.util.spec_from_file_location("fossil_run", HERE.parent / "fossilreward" / "run.py")
fossil = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fossil)
roamer, tickets = fossil.roamer, fossil.tickets

# The fossil harness's loaders read these.
fossil.SYMBOLS = """CB2_Overworld CB2_ContinueSavedGame CB2_EnterFieldFromQuestLog CB2_UpdatePartyMenu
CB2_EvolutionSceneUpdate EnterHallOfFame gMain gSaveBlock1Ptr gSaveBlock2Ptr gObjectEvents gPlayerParty
gPlayerPartyCount gPokemonStoragePtr sLockFieldControls gQuestLogState gSaveCounter gSaveFileStatus
sStartMenuCursorPos sStartMenuOrder gPartyMenu gStringVar4 gEnemyParty BattleMainCB2
gActionSelectionCursor CB2_PokeStorage ShowPokemonStorageSystemPC ScriptMenu_YesNo ScriptMenu_Multichoice ShowFieldMessage
ScriptGiveMon ScriptGiveEgg ZeroPlayerPartyMons VarSet VarGet SetWarpDestination DoWarp AddBagItem
BagGetQuantityByItemId EnableNationalPokedex SetMonData GetMonData3 SetMonMoveSlot CalculateMonStats
EvolutionScene GetEvolutionTargetSpecies ShowSelectMovePokemonSummaryScreen GetSetPokedexFlag
SpeciesToNationalPokedexNum FlagSet FlagClear RemoveBagItem BagPrintTextOnWindow CB2_BagMenuRun gBagMenuState
AGBAssert Alloc Free gHeap VMap""".split()
fossil.CONSTANTS = """SPECIES_PIDGEY SPECIES_KADABRA SPECIES_ALAKAZAM SPECIES_ONIX SPECIES_STEELIX
SPECIES_MACHOKE SPECIES_CLAMPERL SPECIES_MEWTWO SPECIES_PERSIAN MON_DATA_SPECIES EB_TRADE_SPECIES EB_TRADE_LEVEL EB_TRADE_OT_ID
ITEM_METAL_COAT ITEM_EVERSTONE ITEM_ORANGE_MAIL ITEM_MASTER_BALL MON_DATA_NICKNAME MON_DATA_HELD_ITEM
MON_DATA_HP_EV MON_DATA_SPEED_EV MON_DATA_FRIENDSHIP MON_DATA_MARKINGS MON_DATA_HP MON_DATA_STATUS
MON_DATA_EXP EVO_MODE_TRADE
MOVEMENT_ACTION_WALK_IN_PLACE_FASTER_DOWN MOVEMENT_ACTION_WALK_IN_PLACE_FASTER_UP
MOVEMENT_ACTION_WALK_IN_PLACE_FASTER_LEFT MOVEMENT_ACTION_WALK_IN_PLACE_FASTER_RIGHT
OBJ_EVENT_GFX_LITTLE_GIRL EB_TRADE_COOLDOWN_STEPS FLAG_TEMP_1 FLAG_SYS_POKEMON_GET
ITEM_SHAME_NOTE FLAG_EB_NINA_TIER_LOW FLAG_EB_NINA_TIER_HIGH""".split()
fossil.MAPS = {"LAV": "LavenderTown_PokemonCenter_1F", "LAV2F": "LavenderTown_PokemonCenter_2F",
               "TOWN": "LavenderTown", "ROUTE8": "Route8"}


def constants(args):
    """Like the fossil harness's, with the Pokémon data and move headers too."""
    real = subprocess.run

    def with_more_headers(command, **kwargs):
        headers = ("pokemon", "event_objects", "event_object_movement", "earthbrown")
        kwargs["input"] = "".join(f'#include "constants/{h}.h"\n' for h in headers) + kwargs["input"]
        return real(command, **kwargs)

    fossil.subprocess.run = with_more_headers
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
        if name.startswith(("LavenderTown_PokemonCenter_1F_Text_", "LavenderTown_PokemonCenter_2F_Text_")):
            texts[address] = name
    missing = set(fossil.SYMBOLS) - set(found)
    if missing:
        sys.exit(f"{rom}.elf is missing symbols: {sorted(missing)}")
    return found, texts


def script_source():
    helpers = (HERE.parent / "dojohint" / "dojo_hint_test.lua").read_text(encoding="utf-8")
    helpers, divider, _ = helpers.partition("-- Dojo\n")
    if not divider:
        sys.exit("the field helpers could not be found in the Dojo test")
    return helpers + (HERE / "trade_evo_test.lua").read_text(encoding="utf-8")


def encode(text):
    """The bytes of an in-game string, as hex, from charmap.txt."""
    table = {}
    for line in (REPO / "charmap.txt").read_text(encoding="utf-8").splitlines():
        match = re.match(r"'(\\?.)'\s*=\s*([0-9A-F]{2})\s*$", line.split("@")[0].strip())
        if match:
            table[match.group(1)] = match.group(2).lower()
    escapes = {"\n": "\\n", "\f": "\\p", "\v": "\\l", "'": "\\'"}
    return "".join(table[escapes.get(c) or c] if (escapes.get(c) or c) in table else table[c] for c in text)


# The dialogue as it must appear. "\f" starts a new page, "\n" a new line.
TEXT = {
    "biscuit": "BISCUIT",
    "hey": "Hey! Your ",
    "looks": "\nlooks interesting!\fCan I trade you my friend\n",
    "question": "?",
    "changed": "Wait\u2026 I changed my mind.\nCan you give me my friend back?",
    "dont": "You don't have my friend\nanymore? But\u2026\fI wanted them back!\nI miss my friend!",
    "waah": "Waaaah!",
    "monster": "YOU'RE A MONSTER!!!\nI HATE YOU!!!",
    "nina": "NINA",
    "maude": "MAUDE",
    "note1": "NINA left without her friend.\nWalk 5,376 steps, then see her in\nLAVENDER's POK\u00e9MON CENTER.",
    "note2": "NINA left without her friend again.\nWalk 10,752 steps, then see her in\nLAVENDER's POK\u00e9MON CENTER.",
    "note3": "How many times do we have to\nteach you this lesson, old man?\nWalk 21,504 steps. See NINA.",
    "noroom1": "5,376",
}

# What the previous implementation logged when it made the saves in fixtures/.
PREVIOUS = {
    "pending": {
        "original": "992517bd4f43c4abc5bbbebbbcccbbff02000202bbbbbbbbbbffff05f45d0000bf662b16c6678d16"
                    "c269d91cfe66d342d666d316d666d316d63efb34993c0790d666d3169666d31682bbd316d6d3d316"
                    "0800000028ff54005c002c0025005a006a003e00",
        "id": "bd172599abc4434f",
        "hers": "70f2fd0800009eaa",
    },
    "in-pc": {
        "original": "ffbd82254f43c4abc5bbbebbbcccbbff20000202bbbbbbbbbbffff00f76a0000b0a66eacfdd54708"
                    "b0fe468eb0fe468eb0fe468eb0fe468ed9febe8ea0ff188ea4f14c84f0fe468ee423468eb0b8468e"
                    "0000000028ff570057002b001d00610065003e00",
        "id": "2582bdffabc4434f",
        "hers": "a669cccf00009eaa",
    },
    "released": {
        "original": "ffbd82254f43c4abc5bbbebbbcccbbff20000202bbbbbbbbbbffff051f2e0000b0a66eacfdd54708"
                    "b0fe468e98fe46dab0fe468eb0fe468ed9febe8ea0ff188ea4f14c84f0fe468ee423468eb04b468e"
                    "0800000028ff53005b002b001d006b0065003e00",
        "id": "2582bdffabc4434f",
        "hers": "debdf87000009eaa",
    },
}
# What the build before this one logged when it made the other fixtures.
EARLIER = json.loads((HERE / "fixtures" / "earlier.json").read_text(encoding="utf-8"))
FIXTURES = {name: HERE / "fixtures" / f"previous-{name}-save.bin" for name in PREVIOUS}
FIXTURES.update({name: HERE / "fixtures" / f"{name}-save.bin" for name in EARLIER})


def route8_grass():
    """Two side by side tall grass tiles on Route 8, out of every trainer's sight."""
    layouts = json.loads((REPO / "data/layouts/layouts.json").read_text())["layouts"]
    data = json.loads((REPO / "data/maps/Route8/map.json").read_text())
    layout = next(entry for entry in layouts if entry.get("id") == data["layout"])
    blocks = (REPO / layout["blockdata_filepath"]).read_bytes()
    attributes = (REPO / "data/tilesets/primary/general/metatile_attributes.bin").read_bytes()
    primary = [value & 0x1FF for (value,) in struct.iter_unpack("<I", attributes)]
    width = layout["width"]
    cells = [value for (value,) in struct.iter_unpack("<H", blocks)]

    def seen(x, y):
        for npc in data["object_events"]:
            reach = int(npc.get("trainer_sight_or_berry_tree_id", "0")) + 3
            dx, dy = abs(npc["x"] - x), abs(npc["y"] - y)
            if (dx <= 1 and dy <= reach) or (dy <= 1 and dx <= reach):
                return True
        return False

    def grass(x, y):
        value = cells[y * width + x]
        metatile = value & 0x3FF
        return not (value >> 10) & 3 and metatile < len(primary) and primary[metatile] == 2 and not seen(x, y)

    for y in range(layout["height"]):
        for x in range(width - 1):
            if grass(x, y) and grass(x + 1, y):
                return [x, y]
    sys.exit("no safe grass on Route 8")


def exit_workspace():
    """The bytes the exit's search asks for on the Center's map."""
    layouts = json.loads((REPO / "data/layouts/layouts.json").read_text())["layouts"]
    data = json.loads((REPO / "data/maps/LavenderTown_PokemonCenter_1F/map.json").read_text())
    layout = next(entry for entry in layouts if entry.get("id") == data["layout"])
    return (layout["width"] * layout["height"] * 3 + 3) // 4 * 4


def key_items():
    """Thirty retail Key Items, enough to fill the pocket."""
    items = json.loads((REPO / "src/data/items.json").read_text(encoding="utf-8"))["items"]
    return [index for index, item in enumerate(items)
            if item["pocket"] == "POCKET_KEY_ITEMS" and item["itemId"] != "ITEM_NONE"][:30]


def slots(save):
    """Each save slot's counter, party and kept trade record, from the .sav."""
    data = save.read_bytes()
    found = []
    for first in (0, 14):
        parts, counter = {}, None
        for sector in range(first, first + 14):
            raw = data[sector * 0x1000:(sector + 1) * 0x1000]
            identity, _, signature, count = struct.unpack("<HHII", raw[0xFF4:])
            if signature == 0x08012025:
                parts[identity], counter = raw[:3968], count
        if len(parts) == 14:
            block = b"".join(parts[i] for i in range(1, 5))
            flags = block[0xEE0 + 0x4AD // 8]
            tier = (flags >> (0x4AD % 8)) & 1 | ((flags >> (0x4AE % 8)) & 1) << 1
            notes = sum(struct.unpack_from("<H", block, 0x3B8 + 4 * slot)[0] == 348 for slot in range(30))
            found.append((counter, first, (tier, notes), block[0x348C:0x348C + 0xC4]))
    return sorted(found, reverse=True)


def check_slots(save, expected):
    """expected: see SLOTS."""
    found = slots(save)
    if len(found) != 2:
        raise RuntimeError(f"{save} does not hold two whole slots")
    for name, (wanted, reminder), (counter, _, state, kept) in zip(("newest", "older"), expected, found):
        pending = kept[:2] == b"\x54\x42"
        # With nothing pending only the girl's partner, from 0x74, is stored.
        if pending != wanted or (not wanted and any(kept[:0x74])) or (wanted and any(kept[0x74:])):
            raise RuntimeError(f"{name} slot of {save} has pending={pending}, wanted {wanted}")
        if state != reminder:
            raise RuntimeError(f"{name} slot of {save} has tier and notes {state}, wanted {reminder}")
    return 2


def damage_newest(save):
    """Flip a byte in the newest slot's party sector so its checksum fails."""
    first = slots(save)[0][1]
    data = bytearray(save.read_bytes())
    for sector in range(first, first + 14):
        if struct.unpack("<H", data[sector * 0x1000 + 0xFF4:sector * 0x1000 + 0xFF6])[0] == 1:
            data[sector * 0x1000 + 0x38] ^= 0xFF
    save.write_bytes(data)


def run_job(args, mgba, rom, folder, config, save, damage=False):
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    if save and not save.exists():
        raise RuntimeError(f"no save to continue: {save}")
    path = Path(shutil.copy(f"{rom}.gba", folder / "game.gba"))
    if save:
        shutil.copy(save, path.with_suffix(".sav"))
        if damage:
            damage_newest(path.with_suffix(".sav"))
    log, script = folder / "run.log", folder / "autorun.lua"
    config = dict(config, log=str(log), dir=folder.as_posix())
    script.write_text("local CFG = " + tickets.lua(config) + "\n" + script_source(), encoding="utf-8")
    (mgba.parent / "qt.ini").write_text(roamer.autorun_entry(script))
    command = [str(mgba)]
    for option in ("videoSync=0", "audioSync=0", "mute=1", "fpsTarget=2400"):
        command += ["-C", option]
    process = subprocess.Popen(command + [str(path)])
    expect = config["opts"].get("expectAssert")
    try:
        deadline = time.time() + args.timeout
        while time.time() < deadline and process.poll() is None and "done" not in tickets.read_log(log):
            if expect and "assert_stop" in tickets.read_log(log):
                deadline = min(deadline, time.time() + 20)  # time for the script to carry on, if it can
                expect = False
            time.sleep(0.5)
    finally:
        if process.poll() is None:
            process.kill()  # only the mGBA process started here
            process.wait()
    result = tickets.read_log(log)
    # An old build that stops on the assert may never run another frame.
    stopped = config["opts"].get("expectAssert") and "assert_stop" in result and "done" not in result
    if stopped and "error" not in result:
        result.update(done="1", checks="0", party="-", stopped="1")
    if "error" in result or "done" not in result:
        reason = result.get("error") or ("script ran but did not finish" if result else "script never ran")
        raise RuntimeError(f"{reason} (see {log})")
    return result


# name: (phase, job whose save to continue or a fixture's name, extra options)
JOBS = {
    "trade": ("trade", None),
    "trade-reload": ("tradeReload", "trade"),
    "repeated": ("repeated", "trade-reload"),
    "older-slot": ("olderSlot", "trade-reload"),
    "item": ("item", None),
    "item-reload": ("itemReload", "item"),
    "item-final": ("itemFinal", "item-reload"),
    "blocked": ("blocked", None),
    "gates": ("gates", None),
    "pc": ("pc", None),
    "pc-reload": ("pcReload", "pc"),
    "release": ("release", None),
    "exits": ("exits", None),
    "wait": ("wait", "release"),
    "wait-boundary": ("waitBoundary", "wait"),
    "wait-final": ("waitFinal", "wait-boundary"),
    "apology": ("apology", "wait-final"),
    "door-boundary": ("doorBoundary", "release"),
    "replacement": ("replacement", "apology"),
    "replacement-reload": ("replacementReload", "replacement"),
    "tier-2-wait": ("tierWait", "replacement-reload", {"tier": 2}),
    "tier-2-return": ("tierReturn", "tier-2-wait", {"tier": 2}),
    "tier-3-wait": ("tierWait", "tier-2-return", {"tier": 3}),
    "tier-3-return": ("tierReturn", "tier-3-wait", {"tier": 3}),
    "tier-4-wait": ("tierWait", "tier-3-return", {"tier": 4}),
    "tier-4-return": ("tierReturn", "tier-4-wait", {"tier": 4}),
    "tier-older-slot": ("tierOlderSlot", "tier-2-wait"),
    "recovered": ("recovered", None),
    "pocket": ("pocket", None),
    "stock": ("stockSave", "wait"),
    "after-stock": ("afterStock", "stock"),
    "previous": ("previousHere", "pending"),
    "previous-in-pc": ("previousInPc", "in-pc"),
    "previous-released": ("previousReleased", "released"),
    "upgrade-waiting": ("upgradeWaiting", "girl-waiting"),
    "upgrade-waiting-reload": ("upgradeWaitingReload", "upgrade-waiting"),
    "upgrade-older-slot": ("upgradeOlderSlot", "girl-waiting"),
    "upgrade-returned": ("upgradeReturned", "girl-returned"),
    "upgrade-maude": ("upgradeKept", "girl-kept", {"trader": "maude"}),
    "upgrade-maude-reload": ("upgradeKeptReload", "upgrade-maude", {"trader": "maude"}),
    "upgrade-replacement": ("upgradeKept", "girl-replacement"),
    "upgrade-replacement-reload": ("upgradeKeptReload", "upgrade-replacement"),
    "facilities": ("facilities", "trade"),
    "old-save": ("oldSave", None),
    "old-save-upgrade": ("oldSaveUpgrade", "old-save"),
    "low-memory-first": ("lowMemory", None, {"leave": "first"}),
    "low-memory-second": ("lowMemory", None, {"leave": "second"}),
    "low-memory-short": ("lowMemory", None, {"leave": "short"}),
    "low-memory-exact": ("lowMemory", None, {"leave": "exact"}),
    "no-route": ("lowMemory", None, {"leave": "noRoute"}),
    "low-memory-reload": ("lowMemoryReload", "low-memory-first"),
}
# Only with --prefix.
PREFIX_JOBS = {
    "prefix-low-memory-first": ("lowMemory", None, {"leave": "first", "expectAssert": True, "trader": "maude"}),
    "prefix-low-memory-second": ("lowMemory", None, {"leave": "second", "expectAssert": True, "trader": "maude"}),
}
STOCK_JOBS = {"old-save", "stock"}
# Jobs that load a save after damaging its newest slot.
DAMAGED = {"older-slot", "tier-older-slot", "upgrade-older-slot"}
# What the two slots of a job's save must hold, newest first: is a trade pending,
# and the (tier, notes held).
SLOTS = {
    "trade": ((True, (0, 0)), (True, (0, 0))),
    "trade-reload": ((False, (0, 0)), (True, (0, 0))),
    "wait": ((True, (1, 1)), (True, (1, 1))),
    "apology": ((True, (1, 0)), (True, (1, 1))),
    "replacement-reload": ((True, (2, 1)), (False, (1, 0))),
    "tier-2-wait": ((True, (2, 1)), (True, (2, 1))),
    "tier-3-wait": ((True, (3, 1)), (True, (3, 1))),
    "tier-4-wait": ((True, (3, 1)), (True, (3, 1))),
    "stock": ((True, (1, 1)), (True, (1, 1))),
}


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--mgba", default=r"C:\mGBA-0.11.0\mGBA.exe")
    parser.add_argument("--msys", default=r"C:\msys64")
    parser.add_argument("--earthbrown", default=str(REPO / "pokeearthbrown"))
    parser.add_argument("--stock", default=str(REPO / "pokefirered_rev1"),
                        help="stock FireRed 1.1, for the two stock jobs")
    parser.add_argument("--prefix", help="an older build, without extension, for the prefix jobs")
    parser.add_argument("--workdir", default=str(REPO / "build" / "tradeevo-test"),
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
    jobs = dict(JOBS, **PREFIX_JOBS) if args.prefix else JOBS
    run = args.jobs or list(jobs)
    unknown = set(run) - set(jobs)
    if unknown:
        sys.exit(f"unknown jobs (prefix jobs need --prefix): {sorted(unknown)}")
    # Private copies, taken now: a later rebuild does not reach this run.
    sources = {"earthbrown": args.earthbrown, "stock": args.stock, "prefix": args.prefix}
    wanted = {"prefix" if name in PREFIX_JOBS else "stock" if name in STOCK_JOBS else "earthbrown" for name in run}
    roms = {}
    for build in wanted:
        folder = work / "rom" / build
        folder.mkdir(parents=True, exist_ok=True)
        for extension in ("gba", "elf"):
            shutil.copy(f"{sources[build]}.{extension}", folder / f"rom.{extension}")
        roms[build] = str(folder / "rom")
    loaded = {}
    stub = list(roamer.build_stub(args, work))
    text = {name: encode(value) for name, value in TEXT.items()}
    options = {"grass": route8_grass(), "text": text, "previous": PREVIOUS, "earlier": EARLIER,
               "workspace": exit_workspace(), "keyItems": key_items()}
    failed, checks, broken = 0, 0, set()
    for name in run:
        phase, source, *extra = jobs[name]
        started = time.time()
        build = "prefix" if name in PREFIX_JOBS else "stock" if name in STOCK_JOBS else "earthbrown"
        try:
            if source in broken:
                raise RuntimeError(f"not run: it continues {source}, which failed")
            if build not in loaded:
                scratch.preflight("tradeevo", [roms[build]], script_source(), stub, {"SCRATCH": 100})
                loaded[build] = symbols(args, roms[build])
            syms, texts = loaded[build]
            fixture = FIXTURES.get(source)
            previous = tickets.read_log(work / source / "run.log") if source and not fixture else {}
            config = {"phase": phase, "opts": dict(options, name=source or "", **(extra[0] if extra else {})),
                      "prev": previous,
                      "sym": syms, "text": texts, "const": const, "map": numbers, "grid": grids, "stub": stub}
            save = fixture or (work / source / "game.sav" if source else None)
            result = run_job(args, mgba, roms[build], work / name, config, save, name in DAMAGED)
            checks += int(result["checks"])
            if name in SLOTS:
                checks += check_slots(work / name / "game.sav", SLOTS[name])
            verdict = f"PASS  {result['checks']:>3} checks  party={result['party']}"
            if "assert_line" in result:
                verdict += f"  assert at {result['assert_file']}:{result['assert_line']}"
                if "stopped" in result:
                    verdict += ", the game ran no further"
        except (RuntimeError, OSError, ValueError, KeyError) as error:
            failed += 1
            broken.add(name)
            verdict = f"FAIL: {error}"
        print(f"{name:<26} {time.time() - started:4.0f}s  {verdict}", flush=True)

    print(f"{len(run)} jobs, {checks} checks in the passing jobs, {failed} failed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
