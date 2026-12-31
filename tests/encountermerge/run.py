#!/usr/bin/env python3
"""Wild encounter merge test: EarthBrown against stock FireRed 1.1.

Builds needed:
  make compare_firered_rev1
  make earthbrown

On every map a merge batch has edited, each of the 12 land slots is met by
walking in the grass or on the cave floor of a new game, in both ROMs. The one
thing controlled is the 0-99 land slot roll. Expected results are the retail
FireRed table from wild_encounters.json for stock, and that table with INTENDED
(land) or AQUA_INTENDED (Surf and fishing) applied for EarthBrown, so a mistake in EarthBrown's data does not become the
expectation. The Safari Zone table is met in Safari battles. Three unedited
floors are checked too, for species that left a neighboring floor.

The stock results are then judged once against EarthBrown's expectations, and
every merged slot must be rejected.

The aquatic jobs run on both ROMs. Each spot is reached on foot or by Surf with
button input. On a Surf map the player takes the game's own Surf prompt and
every slot is met by moving on the water. On a fishing map every slot is met by
casting the rod registered to SELECT, recasting until a bite, and pressing A on
the hook message. (Retail FireRed has no timed reel press: after a bite,
Fishing7 goes straight to the hook message.) The controlled values are the 0-99
water or fishing slot roll and the level roll, which is set to the lowest level
and, on each merged slot, also to the highest. Route 19 is fished from the shore
with no badge and no Pokemon that knows Surf.

Setup that skips the game: for the land slot checks the player is warped straight to
the encounter row, trainers are marked defeated, the party is one level 100
Mewtwo, and Safari mode is switched on without paying at the gate.

The "walks" job, EarthBrown only, starts at a normal entrance of each batch 2
map and walks to the encounter row with the game's own Surf, Cut, Strength, ice,
door, ladder and switch handling. It sets the badges the walk needs, keeps wild
Pokemon away with a Repel counter until the goal, and then meets the new species
there. It does not play the story up to that entrance. Batch 1's access is only
checked from the map layouts.

The aquatic jobs warp a new game to the entrance, mark trainers defeated, give a
level 100 Mewtwo, set badges 1-5 (none on Route 19), add the three rods to the
Bag, write the registered item, and use the Repel counter on the way. No story
flags are set and the story is not played up to the entrance.

mGBA reads its autorun script from qt.ini beside the executable, so this copies
the portable folder once per job into the work folder and runs those copies.
Jobs run side by side; use --only to run some of them.
"""
import argparse
import concurrent.futures
import importlib.util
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


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


roamer = load("roamer_run", HERE.parent / "roamer" / "run.py")
sys.modules["run"] = roamer  # alteringcave imports the roamer runner as "run"
cave = load("alteringcave_run", HERE.parent / "alteringcave" / "run.py")
audit = load("encounteraudit_run", HERE.parent / "encounteraudit" / "run.py")
paths = load("encountermerge_paths", HERE / "paths.py")

SYMBOLS = """CB2_Overworld BattleMainCB2 gMain gSaveBlock1Ptr sLockFieldControls gQuestLogState gPlayerParty
gBattleMons gBattleTypeFlags gActionSelectionCursor ZeroPlayerPartyMons ScriptGiveMon SetMonMoveSlot
SetWarpDestination DoWarp ChooseWildMonIndex_Land EnterSafariMode ExitSafariMode gPlayerAvatar AddBagItem
ChooseWildMonIndex_WaterRock ChooseWildMonIndex_Fishing ChooseWildMonLevel""".split()

WEIGHTS = (20, 20, 10, 10, 10, 10, 5, 5, 4, 4, 1, 1)

# Batch 1. map: (folder, row y, left x, right x, entrance, field moves needed from it)
BATCH1_MAPS = {
    "MAP_ROUTE4": ("Route4", 15, 77, 84, 1, set()),        # Mt. Moon exit
    "MAP_ROUTE7": ("Route7", 4, 11, 18, "left", set()),    # from Celadon
    "MAP_ROUTE8": ("Route8", 12, 36, 45, 0, {"cut"}),      # Underground Path
    "MAP_ROUTE24": ("Route24", 27, 3, 5, "down", set()),   # from Cerulean
    "MAP_ROUTE25": ("Route25", 4, 1, 8, "left", set()),    # from Route 24
}
LOST_CAVE = ["MAP_FIVE_ISLAND_LOST_CAVE_ROOM%d" % room for room in (11, 12, 13, 14)]
# map: (folder, row y, left x, right x). Batch 1, batch 2, then unedited neighbor floors.
MAPS = {name: spec[:4] for name, spec in BATCH1_MAPS.items()}
MAPS.update({
    "MAP_ROUTE23": ("Route23", 65, 13, 18),
    "MAP_ROUTE14": ("Route14", 19, 7, 11),
    "MAP_ROUTE15": ("Route15", 10, 59, 65),
    "MAP_MT_EMBER_EXTERIOR": ("MtEmber_Exterior", 43, 20, 26),
    "MAP_SAFARI_ZONE_CENTER": ("SafariZone_Center", 23, 14, 21),
    "MAP_SEAFOAM_ISLANDS_1F": ("SeafoamIslands_1F", 3, 7, 14),
    "MAP_SEAFOAM_ISLANDS_B1F": ("SeafoamIslands_B1F", 1, 15, 22),
    "MAP_SEAFOAM_ISLANDS_B3F": ("SeafoamIslands_B3F", 3, 4, 11),
    "MAP_SEAFOAM_ISLANDS_B4F": ("SeafoamIslands_B4F", 1, 21, 28),
    **{name: ("LostCave_Room%s" % name.rsplit("ROOM", 1)[1], 2, 2, 8) for name in LOST_CAVE},
    "MAP_FOUR_ISLAND_ICEFALL_CAVE_B1F": ("IcefallCave_B1F", 7, 8, 12),
    "MAP_POKEMON_MANSION_3F": ("PokemonMansion_3F", 4, 8, 15),
    "MAP_POKEMON_MANSION_B1F": ("PokemonMansion_B1F", 3, 1, 8),
    "MAP_FOUR_ISLAND_ICEFALL_CAVE_1F": ("IcefallCave_1F", 15, 2, 9),
    "MAP_POKEMON_MANSION_1F": ("PokemonMansion_1F", 3, 1, 8),
    "MAP_POKEMON_MANSION_2F": ("PokemonMansion_2F", 3, 13, 20),
})
SAFARI = {"MAP_SAFARI_ZONE_CENTER"}
# The merge: map -> slot -> (species, level). Every other slot stays retail.
INTENDED = {
    "MAP_ROUTE4": {3: ("SANDSHREW", 10), 9: ("SANDSHREW", 8)},
    "MAP_ROUTE7": {3: ("VULPIX", 18)},
    "MAP_ROUTE8": {4: ("VULPIX", 18)},
    "MAP_ROUTE24": {4: ("BELLSPROUT", 13)},
    "MAP_ROUTE25": {4: ("BELLSPROUT", 13), 7: ("BELLSPROUT", 12)},
    "MAP_ROUTE23": {3: ("SANDSLASH", 44)},
    "MAP_ROUTE14": {6: ("WEEPINBELL", 28), 7: ("WEEPINBELL", 30)},
    "MAP_ROUTE15": {6: ("WEEPINBELL", 28), 9: ("WEEPINBELL", 28), 11: ("WEEPINBELL", 30)},
    "MAP_MT_EMBER_EXTERIOR": {8: ("MAGMAR", 38), 10: ("MAGMAR", 40)},
    "MAP_SAFARI_ZONE_CENTER": {4: ("PINSIR", 23)},
    "MAP_SEAFOAM_ISLANDS_1F": {1: ("SLOWPOKE", 29)},
    "MAP_SEAFOAM_ISLANDS_B1F": {1: ("SLOWPOKE", 31)},
    "MAP_SEAFOAM_ISLANDS_B3F": {4: ("SLOWBRO", 32)},
    "MAP_SEAFOAM_ISLANDS_B4F": {4: ("SLOWBRO", 32)},
    **{name: {6: ("MISDREAVUS", 20), 9: ("MISDREAVUS", 22), 11: ("MISDREAVUS", 22)} for name in LOST_CAVE},
    "MAP_FOUR_ISLAND_ICEFALL_CAVE_B1F": {6: ("SNEASEL", 30), 9: ("SNEASEL", 30), 11: ("SNEASEL", 30)},
    "MAP_POKEMON_MANSION_3F": {7: ("MUK", 32)},
    "MAP_POKEMON_MANSION_B1F": {7: ("MUK", 34)},
}
# Species that must still be met on a map, in both ROMs.
RETAINED = {
    "MAP_ROUTE4": ["EKANS"], "MAP_ROUTE7": ["GROWLITHE"], "MAP_ROUTE8": ["GROWLITHE"],
    "MAP_ROUTE24": ["ODDISH"], "MAP_ROUTE25": ["ODDISH"],
    "MAP_ROUTE23": ["SPEAROW", "ARBOK"], "MAP_ROUTE14": ["ODDISH"], "MAP_ROUTE15": ["ODDISH"],
    "MAP_MT_EMBER_EXTERIOR": ["SPEAROW"], "MAP_SAFARI_ZONE_CENTER": ["VENONAT", "SCYTHER"],
    "MAP_SEAFOAM_ISLANDS_1F": ["PSYDUCK"], "MAP_SEAFOAM_ISLANDS_B1F": ["PSYDUCK", "GOLDUCK"],
    "MAP_SEAFOAM_ISLANDS_B3F": ["GOLDUCK", "PSYDUCK"], "MAP_SEAFOAM_ISLANDS_B4F": ["GOLDUCK", "PSYDUCK"],
    **{name: ["MURKROW"] for name in LOST_CAVE},
    "MAP_FOUR_ISLAND_ICEFALL_CAVE_B1F": ["SWINUB"],
    "MAP_POKEMON_MANSION_3F": ["GRIMER"], "MAP_POKEMON_MANSION_B1F": ["GRIMER"],
    "MAP_FOUR_ISLAND_ICEFALL_CAVE_1F": ["DELIBIRD", "SWINUB"],
    "MAP_POKEMON_MANSION_1F": ["WEEZING"], "MAP_POKEMON_MANSION_2F": ["WEEZING"],
}
# Each job is one mGBA run per ROM.
JOBS = {
    "batch1": list(BATCH1_MAPS),
    "routes": ["MAP_ROUTE23", "MAP_ROUTE14", "MAP_ROUTE15", "MAP_MT_EMBER_EXTERIOR"],
    "safari": ["MAP_SAFARI_ZONE_CENTER"],
    "seafoam": ["MAP_SEAFOAM_ISLANDS_%s" % floor for floor in ("1F", "B1F", "B3F", "B4F")],
    "lostcave": LOST_CAVE,
    "deep": ["MAP_FOUR_ISLAND_ICEFALL_CAVE_B1F", "MAP_POKEMON_MANSION_3F", "MAP_POKEMON_MANSION_B1F"],
    "floors": ["MAP_FOUR_ISLAND_ICEFALL_CAVE_1F", "MAP_POKEMON_MANSION_1F", "MAP_POKEMON_MANSION_2F"],
}


def family(prefix, floors):
    return {"MAP_%s_%s" % (prefix, floor) for floor in floors.split()}


SEAFOAM = family("SEAFOAM_ISLANDS", "1F B1F B2F B3F B4F")
ICEFALL = family("FOUR_ISLAND_ICEFALL_CAVE", "ENTRANCE 1F B1F")
MANSION = family("POKEMON_MANSION", "1F 2F 3F B1F")
CAVE_ROOMS = {"MAP_FIVE_ISLAND_LOST_CAVE_ROOM%d" % room for room in range(1, 15)}
NO_MARSH = "route23_no_marsh"  # the one walk that must be stopped
ROUTE23_MARSH_GUARD_Y = 94
# Route 23's guards fire in order, keyed on this variable. It is 1 after the
# Boulder Badge guard at Route 22's gate, and each guard passed adds one.
VAR_MAP_SCENE_ROUTE23 = 0x405F
ROUTE23_SCENE = {NO_MARSH: 5, "route23": 6}  # its value when the walk ends
# (name, (entrance map, warp or connection), goal map, field moves, badges held,
# maps that may be entered, description). Cut needs badge 2, Strength 4, Surf 5.
WALKS = [
    (NO_MARSH, ("MAP_ROUTE23", 2), "MAP_ROUTE23", {"surf"}, 5, None,
     "Route 23 without the Marsh Badge; its guard must stop the walk"),
    ("route23", ("MAP_ROUTE23", 2), "MAP_ROUTE23", {"surf"}, 6, None,
     "Route 22 gate, past the badge guards, Surf across"),
    ("route14", ("MAP_ROUTE14", "right"), "MAP_ROUTE14", {"cut"}, 2, None, "from Route 13, Cut"),
    ("route15", ("MAP_ROUTE15", "right"), "MAP_ROUTE15", set(), 0, None, "from Route 14"),
    ("ember", ("MAP_MT_EMBER_EXTERIOR", 0), "MAP_MT_EMBER_EXTERIOR", {"strength"}, 4, None,
     "from Kindle Road, Strength"),
    ("safari", ("MAP_SAFARI_ZONE_CENTER", 0), "MAP_SAFARI_ZONE_CENTER", set(), 0, None, "from the gate"),
    *[("seafoam_" + floor.lower(), ("MAP_SEAFOAM_ISLANDS_1F", 3), "MAP_SEAFOAM_ISLANDS_" + floor, set(), 5,
       SEAFOAM, "from Route 20 by ladders") for floor in ("1F", "B1F", "B3F", "B4F")],
    *[("lostcave_" + name.rsplit("ROOM", 1)[1], ("MAP_FIVE_ISLAND_LOST_CAVE_ROOM1", 0), name, set(), 0,
       CAVE_ROOMS, "from Room 1 through the branching doors") for name in LOST_CAVE],
    ("icefall", ("MAP_FOUR_ISLAND_ICEFALL_CAVE_ENTRANCE", 0), "MAP_FOUR_ISLAND_ICEFALL_CAVE_B1F", {"surf"}, 5,
     ICEFALL, "from Four Island, Surf, then down through the ice"),
    ("mansion_3f", ("MAP_POKEMON_MANSION_1F", 1), "MAP_POKEMON_MANSION_3F", set(), 0, MANSION,
     "from the front door by stairs"),
    ("mansion_b1f", ("MAP_POKEMON_MANSION_1F", 1), "MAP_POKEMON_MANSION_B1F", set(), 0, MANSION,
     "from the front door, with switches and the 3F drop"),
]

WATER_WEIGHTS = (60, 30, 5, 4, 1)
FISHING_WEIGHTS = (70, 30, 60, 20, 20, 40, 40, 15, 4, 1)
RODS = {"ITEM_OLD_ROD": range(0, 2), "ITEM_GOOD_ROD": range(2, 5), "ITEM_SUPER_ROD": range(5, 10)}
FIELD = {"surf": "water_mons", "fish": "fishing_mons"}
SITE = {"surf": "water", "fish": "fishing"}
# Batch 3. (map, method): {slot: (species, min level, max level)}. Every other slot stays retail.
AQUA_INTENDED = {
    ("MAP_VERMILION_CITY", "fish"): {6: ("STARYU", 15, 25)},
    ("MAP_CINNABAR_ISLAND", "fish"): {6: ("STARYU", 15, 25)},
    ("MAP_SIX_ISLAND_RUIN_VALLEY", "surf"): {1: ("MARILL", 10, 20)},
    ("MAP_FIVE_ISLAND_RESORT_GORGEOUS", "fish"): {6: ("REMORAID", 15, 25)},
    ("MAP_FIVE_ISLAND_WATER_LABYRINTH", "fish"): {6: ("REMORAID", 15, 25)},
    ("MAP_SEVEN_ISLAND_TANOBY_RUINS", "fish"): {6: ("REMORAID", 15, 25)},
    ("MAP_SEVEN_ISLAND_TANOBY_RUINS", "surf"): {2: ("MANTINE", 35, 40)},
    ("MAP_SEVEN_ISLAND_TRAINER_TOWER", "surf"): {2: ("MANTINE", 35, 40)},
    ("MAP_ROUTE19", "fish"): {8: ("KINGLER", 25, 35)},
    ("MAP_ROUTE20", "fish"): {8: ("KINGLER", 25, 35)},
}
# Species that must still be met with that method, in both ROMs.
AQUA_RETAINED = {
    ("MAP_VERMILION_CITY", "fish"): ["MAGIKARP", "HORSEA", "KRABBY", "GYARADOS", "PSYDUCK"],
    ("MAP_CINNABAR_ISLAND", "fish"): ["MAGIKARP", "HORSEA", "KRABBY", "SEADRA"],
    ("MAP_SIX_ISLAND_RUIN_VALLEY", "surf"): ["WOOPER"],
    ("MAP_FIVE_ISLAND_RESORT_GORGEOUS", "fish"): ["HORSEA", "SEADRA", "GYARADOS"],
    ("MAP_FIVE_ISLAND_WATER_LABYRINTH", "fish"): ["HORSEA", "SEADRA", "GYARADOS"],
    ("MAP_SEVEN_ISLAND_TANOBY_RUINS", "fish"): ["HORSEA", "SEADRA", "GYARADOS"],
    ("MAP_SEVEN_ISLAND_TANOBY_RUINS", "surf"): ["TENTACOOL", "TENTACRUEL"],
    ("MAP_SEVEN_ISLAND_TRAINER_TOWER", "surf"): ["TENTACOOL", "TENTACRUEL"],
    ("MAP_ROUTE19", "fish"): ["MAGIKARP", "HORSEA", "KRABBY"],
    ("MAP_ROUTE20", "fish"): ["MAGIKARP", "HORSEA", "KRABBY"],
}
# name: (map, method, entrance, field moves needed, badges held, target, description).
# The entrance is a map connection, or a tile. A Surf target is a row of water
# (y, left x, right x). A fishing target is a shore tile and the way to face.
SPOTS = {
    "vermilion": ("MAP_VERMILION_CITY", "fish", "up", set(), 5, ((20, 12), "L"), "from Route 6"),
    "cinnabar": ("MAP_CINNABAR_ISLAND", "fish", (14, 12), set(), 5, None,
                 "from outside the Pokemon Center, the Fly arrival"),
    "route19": ("MAP_ROUTE19", "fish", "up", set(), 0, ((7, 8), "D"), "from Fuchsia, without Surf"),
    "route20": ("MAP_ROUTE20", "fish", "left", {"surf"}, 5, ((15, 14), "L"), "Surf from Cinnabar"),
    "resort": ("MAP_FIVE_ISLAND_RESORT_GORGEOUS", "fish", "down", {"surf"}, 5, ((11, 11), "L"),
               "surfing in from Water Labyrinth"),
    "labyrinth": ("MAP_FIVE_ISLAND_WATER_LABYRINTH", "fish", "down", {"surf"}, 5, ((17, 12), "R"),
                  "surfing in from Five Island"),
    "tanoby_fish": ("MAP_SEVEN_ISLAND_TANOBY_RUINS", "fish", "up", set(), 5, ((63, 4), "D"),
                    "from Sevault Canyon"),
    "tanoby_surf": ("MAP_SEVEN_ISLAND_TANOBY_RUINS", "surf", "up", {"surf"}, 5, (5, 59, 63),
                    "from Sevault Canyon, Surf prompt"),
    "ruinvalley": ("MAP_SIX_ISLAND_RUIN_VALLEY", "surf", "right", {"surf"}, 5, (19, 23, 27),
                   "from Water Path, Surf prompt"),
    "tower": ("MAP_SEVEN_ISLAND_TRAINER_TOWER", "surf", "down", {"surf"}, 5, (25, 46, 50),
              "from Seven Island, Surf prompt"),
}
NO_SURF = "route19"  # also shows that the game offers no Surf here
AQUA_JOBS = {
    "surf": ["ruinvalley", "tower", "tanoby_surf"],
    "ports": ["vermilion", "cinnabar", "route19"],
    "sevii": ["resort", "labyrinth", "tanoby_fish"],
    "route20": ["route20"],
}


def map_ids():
    """{MAP_ constant: group | number << 8} for every map."""
    by_id = audit.parse_constants()[2]
    return {name: group | number << 8 for (group, number), name in by_id.items()}


def expected():
    """{build: {map: [(species, level)]}} for the 12 land slots."""
    retail = audit.json_slots(audit.load_tables(), "FireRed")
    stock, earthbrown = {}, {}
    for name in MAPS:
        slots = retail[name, "land_mons"][1]
        assert all(low == high for low, high, _ in slots), name
        stock[name] = [(species, level) for level, _, species in slots]
        earthbrown[name] = [INTENDED.get(name, {}).get(i, mon) for i, mon in enumerate(stock[name])]
    return {"stock11": stock, "earthbrown": earthbrown}


def row(name):
    _, y, left, right = MAPS[name]
    return {(x, y) for x in range(left, right + 1)}


def check_access(finder):
    """From the map layouts: rows are encounter tiles, and every walk has a path."""
    world = finder.world
    for name in MAPS:
        assert row(name) <= set(world.encounter_tiles(name, "Walk")), f"{name}: not all encounter tiles"
    for name, (_, _, _, _, entrance, moves) in BATCH1_MAPS.items():
        assert row(name) <= world.reachable(name, entrance, moves), f"{name}: the row cannot be walked to"
        if moves:
            assert not row(name) <= world.reachable(name, entrance, set()), f"{name}: {moves} is not needed"
        print(f"layout access {name}: row reachable from entrance {entrance!r}, "
              f"field moves: {', '.join(sorted(moves)) or 'none'}")

    walks = []
    for name, start, goal, moves, badges, allowed, note in WALKS:
        found = finder.find(start, goal, row(goal), moves, allowed)
        assert found, f"{name}: no path in the map layouts"
        if moves:
            assert not finder.find(start, goal, row(goal), set(), allowed), f"{name}: {moves} is not needed"
        walks.append((name, start, goal, badges, found))
        print(f"layout access {goal}: path of {len(found[1])} steps, {note}")
    return walks


def land_steps(finder, map_name, start, goals):
    """Steps over land from one tile of a map to a goal tile, or None."""
    _, _, tiles = finder.world.load(map_name)
    walls = set().union(*finder.objects(map_name))
    parents, queue = {start: None}, [start]
    for pos in queue:
        if pos in goals:
            steps, end = [], pos
            while parents[pos]:
                pos, step = parents[pos]
                steps.append(step)
            return start, steps[::-1], end
        for key, dx, dy, _ in paths.STEPS:
            new = pos[0] + dx, pos[1] + dy
            if new not in parents and new not in walls and finder.open_tile(tiles, new, set()):
                parents[new] = (pos, ["move", key, map_name, new[0], new[1]])
                queue.append(new)
    return None


def shore_tiles(finder, map_name):
    """{land tile: the way to face from it to water that can be fished}."""
    _, _, tiles = finder.world.load(map_name)
    water = set(finder.world.encounter_tiles(map_name, "Super Rod"))
    walls = set().union(*finder.objects(map_name))
    shore = {}
    for (x, y), tile in tiles.items():
        if tile[0] or finder.water(tile) or (x, y) in walls:
            continue
        for key, dx, dy, _ in paths.STEPS:
            if (x + dx, y + dy) in water and not tiles[x + dx, y + dy][0]:
                shore[x, y] = key
    return shore


def check_aqua(finder):
    """From the map layouts: each spot is water or shore with a path, and needs
    Surf only where it says so. Returns {spot: (walk, target)}."""
    found_paths = {}
    for name, (map_name, method, entrance, moves, _, target, note) in SPOTS.items():
        shore = shore_tiles(finder, map_name)
        if method == "surf":
            y, left, right = target
            goals = {(x, y) for x in range(left, right + 1)}
            assert goals <= set(finder.world.encounter_tiles(map_name, "Surf")), f"{name}: not all encounter water"
        elif target:
            assert shore.get(target[0]) is not None, f"{name}: not a shore tile"
            goals = {target[0]}
        else:
            goals = set(shore)  # the nearest one to the entrance
        if isinstance(entrance, tuple):
            walk = land_steps(finder, map_name, entrance, goals)
        else:
            walk = finder.find((map_name, entrance), map_name, goals, moves, land_start=method == "surf")
        assert walk, f"{name}: no path in the map layouts"
        if moves:
            assert not finder.find((map_name, entrance), map_name, goals, set(), land_start=method == "surf"), \
                f"{name}: {moves} is not needed"
        if method == "surf":
            assert any(step[0] == "surf" for step in walk[1]), f"{name}: the path never takes the Surf prompt"
        else:
            target = (walk[2], shore[walk[2]])
            _, _, tiles = finder.world.load(map_name)
            (x, y), face = target
            dx, dy = next((dx, dy) for key, dx, dy, _ in paths.STEPS if key == face)
            assert (x + dx, y + dy) in set(finder.world.encounter_tiles(map_name, "Super Rod")), \
                f"{name}: not facing water"
        found_paths[name] = (walk, target)
        print(f"layout access {name}: path of {len(walk[1])} steps, {note}, "
              f"field moves: {', '.join(sorted(moves)) or 'none'}")
    return found_paths


def aqua_tables():
    """{build: {(map, method): [(species, min level, max level)]}}."""
    retail = audit.json_slots(audit.load_tables(), "FireRed")
    stock, earthbrown = {}, {}
    for key in AQUA_INTENDED:
        name, method = key
        stock[key] = [(species, *sorted((low, high))) for low, high, species in retail[name, FIELD[method]][1]]
        earthbrown[key] = [AQUA_INTENDED[key].get(i, mon) for i, mon in enumerate(stock[key])]
    return {"stock11": stock, "earthbrown": earthbrown}


def slot_checks(spot):
    """[(log suffix, slot, whether the level roll is set to the highest)]."""
    name, method = SPOTS[spot][:2]
    size = len(WATER_WEIGHTS if method == "surf" else FISHING_WEIGHTS)
    checks = [(str(i), i, False) for i in range(size)]
    checks += [(f"{i}_max", i, True) for i in AQUA_INTENDED[name, method]]
    return checks


def item_id(name):
    text = (REPO / "include/constants/items.h").read_text(encoding="utf-8")
    return int(re.search(rf"#define {name}\s+(\d+)", text).group(1))


def aqua_entry(spot, walk, target, numbers):
    map_name, method, _, moves, badges, _, _ = SPOTS[spot]
    start, steps, end = walk
    casts = []
    for suffix, slot, highest in slot_checks(spot):
        low, high = AQUA_INTENDED[map_name, method].get(slot, (None, 0, 0))[1:]
        cast = {"tag": f"{spot}_{suffix}", "level": high - low if highest else 0, "shot": highest}
        if method == "surf":
            cast["roll"] = sum(WATER_WEIGHTS[:slot])
        else:
            rod, group = next((rod, group) for rod, group in RODS.items() if slot in group)
            cast["rod"] = item_id(rod)
            cast["roll"] = sum(FISHING_WEIGHTS[group.start:slot])
        casts.append(cast)
    entry = {"name": spot, "id": numbers[map_name], "warp": -1, "x": start[0], "y": start[1], "badges": badges,
             "safari": False, "scene": 0, "method": method, "noSurf": spot == NO_SURF,
             "goalX": end[0], "goalY": end[1], "casts": casts,
             "steps": [[s[0], s[1], numbers[s[2]], *s[3:]] for s in steps]}
    if method == "surf":
        entry["meet"] = {"name": spot, "id": numbers[map_name], "y": target[0], "left": target[1],
                         "right": target[2]}
    else:
        entry["face"] = target[1]
    return entry


def judge_aqua(expect, result, spots, tables, ids, names, report=True):
    """(problems, number of checks) for one aquatic run."""
    problems, count = [], 0

    def check(ok, message):
        nonlocal count
        count += 1
        if not ok:
            problems.append(message)

    for field, wanted in (("weights_water", WATER_WEIGHTS), ("weights_fishing", FISHING_WEIGHTS)):
        check(result.get(field) == ",".join(map(str, wanted)), f"{field}: {result.get(field)}")

    for spot in spots:
        map_name, method = SPOTS[spot][:2]
        table = tables[expect][map_name, method]
        weights = WATER_WEIGHTS if method == "surf" else FISHING_WEIGHTS
        tiers = {"Surf": range(len(WATER_WEIGHTS))} if method == "surf" else {
            rod.removeprefix("ITEM_").replace("_", " ").title(): slots for rod, slots in RODS.items()
        }
        shares = {tier: {} for tier in tiers}
        observed = set()
        for suffix, slot, highest in slot_checks(spot):
            species, low, high = table[slot]
            level = high if highest else low
            got = result.get(f"aq_{spot}_{suffix}", "0:0:none").split(":")
            met_species, met_level, site = int(got[0]), int(got[1]), got[2]
            check((met_species, met_level, site) == (ids[species], level, SITE[method]),
                  f"{spot} slot {suffix}: met {names.get(met_species, met_species)} L{met_level} by the {site} roll, "
                  f"wanted {species.title()} L{level} by the {SITE[method]} roll")
            tier = next(tier for tier, slots in tiers.items() if slot in slots)
            entry = shares[tier].setdefault(met_species, [0, set()])
            observed.add(met_species)
            entry[0] += 0 if highest else weights[slot]
            entry[1].add(met_level)
        lost = [s for s in AQUA_RETAINED[map_name, method] if ids[s] not in observed]
        check(not lost, f"{spot}: retained species never met: {lost}")

        # Reached with button input, on the water only when the spot is water.
        state = result.get(f"spot_{spot}", "none")
        wanted = "arrived:%d" % (method == "surf")
        check(state == wanted, f"{spot}: walk ended {state}, wanted {wanted}")
        if spot == NO_SURF:
            check(result.get(f"nosurf_{spot}") == "stayed", f"{spot}: {result.get('nosurf_' + spot)} without Surf")
        if report:
            casts = result.get(f"casts_{spot}")
            print(f"    {spot}" + (f" ({casts} casts)" if casts else ""))
            for tier, species_shares in shares.items():
                parts = []
                for species, (total, levels) in sorted(species_shares.items(), key=lambda kv: -kv[1][0]):
                    parts.append(f"{names.get(species, species)} {total}% L{'/'.join(map(str, sorted(levels)))}")
                print(f"      {tier}  " + ", ".join(parts))
    return problems, count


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
    return {"rom": rom, "sym": sym, "roll": cave.roll_address(args, elf, sym["ChooseWildMonIndex_Land"]),
            "rolls": {"water": after_random(args, elf, sym["ChooseWildMonIndex_WaterRock"]),
                      "fishing": after_random(args, elf, sym["ChooseWildMonIndex_Fishing"]),
                      "level": after_random(args, elf, sym["ChooseWildMonLevel"])}}


def after_random(args, elf, start):
    """The instruction after a function's one call to Random(), where r0 holds its result."""
    listing = subprocess.run([cave.tool(args, "objdump"), "-d", f"--start-address={start}",
                              f"--stop-address={start + 0x30}", str(elf)],
                             check=True, capture_output=True, text=True).stdout
    found = re.findall(r"^\s*([0-9a-f]+):.*\bbl\s+[0-9a-f]+ <Random>", listing, re.M)
    if len(found) != 1:
        sys.exit(f"{elf}: cannot find the roll in the function at {start:#x}")
    return int(found[0], 16) + 4


def run_job(args, build, folder, config):
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    private = folder / "mgba"  # its own qt.ini, so jobs can run side by side
    shutil.copytree(Path(args.mgba).parent, private)
    path = Path(shutil.copy(build["rom"], folder / "game.gba"))
    log, script = folder / "run.log", folder / "autorun.lua"
    config = dict(config, log=str(log), dir=folder.as_posix(), sym=build["sym"], rollAddress=build["roll"],
                  rollAddresses=build["rolls"])
    script.write_text("local CFG = " + cave.lua(config) + "\n"
                      + (HERE / "encounter_merge_test.lua").read_text(encoding="utf-8"), encoding="utf-8")
    (private / "qt.ini").write_text(roamer.autorun_entry(script))
    command = [str(private / Path(args.mgba).name)]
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


def met(result, key):
    """(species, level, Safari battle) logged under key."""
    return tuple(int(v) for v in result.get(key, "0:0:0").split(":"))


def judge(expect, result, maps, walks, tables, ids, names, report=True):
    """Problems with one run, judged against expect's tables."""
    problems = []
    if result.get("weights") != ",".join(map(str, WEIGHTS)):
        problems.append(f"slot weights {result.get('weights')}")

    def show(mon):
        return f"{names.get(mon[0], mon[0])} L{mon[1]}{' in a Safari battle' if mon[2] else ''}"

    def compare(where, key, species, level, safari):
        wanted = (ids[species], level, int(safari))
        if met(result, key) != wanted:
            problems.append(f"{where}: met {show(met(result, key))}, wanted {show(wanted)}")

    for name in maps:
        folder = MAPS[name][0]
        for i, (species, level) in enumerate(tables[expect][name]):
            compare(f"{folder} slot {i}", f"{folder}_{i}", species, level, name in SAFARI)

        # The share each species gets, from what was met and the measured weights.
        share = {}
        for i, weight in enumerate(WEIGHTS):
            species, level, _ = met(result, f"{folder}_{i}")
            total, levels = share.get(species, (0, []))
            share[species] = (total + weight, levels + [level])
        parts = []
        for species, (total, levels) in sorted(share.items(), key=lambda kv: -kv[1][0]):
            span = str(min(levels)) if min(levels) == max(levels) else f"{min(levels)}-{max(levels)}"
            parts.append(f"{names.get(species, species)} {total}% L{span}")
        if report:
            print(f"    {folder}: " + ", ".join(parts))

        lost = [s for s in RETAINED[name] if ids[s] not in share]
        if lost:
            problems.append(f"{folder}: retained species never met: {lost}")

    for name, _, goal, _, _ in walks:
        outcome, _, x, y, step = result.get(f"walk_{name}", "none:0:0:0:0").split(":")
        if name == NO_MARSH:
            # The guard triggers span rows 92-94; the grass is far north of them.
            if outcome != "blocked" or int(y) < ROUTE23_MARSH_GUARD_Y - 4:
                problems.append(f"walk {name}: {outcome} at {x},{y}")
        elif outcome != "arrived":
            problems.append(f"walk {name}: {outcome} at {x},{y} on step {step}")
        else:
            species, level = INTENDED[goal][min(INTENDED[goal])]
            compare(f"walk {name}", f"met_{name}", species, level, goal in SAFARI)
        if name in ROUTE23_SCENE and result.get(f"scene_{name}") != str(ROUTE23_SCENE[name]):
            problems.append(f"walk {name}: guards passed left the scene variable at {result.get('scene_' + name)}")
        if report:
            then = f", then met {show(met(result, 'met_' + name))}" if f"met_{name}" in result else ""
            print(f"    walk {name}: {outcome} at {x},{y}{then}")
    return problems


def check_count(maps, walks):
    """Slot checks, walk outcomes and walk encounters one job judges."""
    return 12 * len(maps) + sum(1 if walk[0] == NO_MARSH else 2 for walk in walks)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--mgba", default=r"C:\mGBA-0.11.0\mGBA.exe")
    parser.add_argument("--msys", default=r"C:\msys64")
    parser.add_argument("--workdir", default=str(REPO / "build" / "encountermerge-test"),
                        help="must be outside %%TEMP%%, or mGBA stops on a warning dialog")
    parser.add_argument("--stock11", default=str(REPO / "pokefirered_rev1"), help="ROM path without extension")
    parser.add_argument("--earthbrown", default=str(REPO / "pokeearthbrown"))
    parser.add_argument("--timeout", type=int, default=1800, help="seconds per mGBA run")
    parser.add_argument("--jobs", type=int, default=4, help="mGBA runs side by side")
    parser.add_argument("--only", nargs="+", choices=[*JOBS, "walks", *AQUA_JOBS], help="run only these jobs")
    args = parser.parse_args()

    work = Path(args.workdir).resolve()
    work.mkdir(parents=True, exist_ok=True)

    finder = paths.Paths(audit)
    walks = check_access(finder)
    aqua_walks = check_aqua(finder)
    ids = cave.species_ids()
    names = {number: name.title() for name, number in ids.items()}
    tables = expected()
    water_tables = aqua_tables()
    numbers = map_ids()

    def entry(name):
        folder, y, left, right = MAPS[name]
        return {"name": folder, "id": numbers[name], "x": left, "y": y, "left": left, "right": right,
                "safari": name in SAFARI, "shot": min(INTENDED.get(name, {0: None}))}

    def walk_entry(name, entrance, goal, badges, found):
        first, where = entrance
        start, steps, end = found
        # A warp number enters through that warp; the game's x and y arguments
        # are signed bytes, too small for Route 23's south entrance.
        warp = where if isinstance(where, int) else -1
        return {"name": name, "id": numbers[first], "warp": warp, "x": start[0], "y": start[1], "badges": badges,
                "safari": goal in SAFARI, "blocked": name == NO_MARSH, "goalX": end[0], "goalY": end[1],
                "scene": VAR_MAP_SCENE_ROUTE23 if goal == "MAP_ROUTE23" else 0,
                "meet": entry(goal), "roll": sum(WEIGHTS[:min(INTENDED[goal])]),
                "steps": [[s[0], s[1], numbers[s[2]], *s[3:]] for s in steps]}

    base = {"stub": list(roamer.build_stub(args, work)), "slotRolls": [sum(WEIGHTS[:i]) for i in range(12)],
            "rods": [item_id(rod) for rod in RODS]}
    builds = {name: snapshot(args, work, name, getattr(args, name)) for name in ("stock11", "earthbrown")}
    scratch.preflight("encountermerge", [getattr(args, name) for name in builds],
                      (HERE / "encounter_merge_test.lua").read_text(encoding="utf-8"), base["stub"])

    runs = [(build, job, maps, []) for build in builds for job, maps in JOBS.items()]
    runs.append(("earthbrown", "walks", [], walks))
    runs += [(build, job, [], []) for build in builds for job in AQUA_JOBS]
    if args.only:
        runs = [r for r in runs if r[1] in args.only]

    def execute(run):
        build, job, maps, job_walks = run
        config = dict(base, maps=[entry(name) for name in maps], walks=[walk_entry(*w) for w in job_walks],
                      spots=[aqua_entry(spot, *aqua_walks[spot], numbers) for spot in AQUA_JOBS.get(job, [])])
        folder, started = work / f"{build}-{job}", time.time()
        try:
            result, error = run_job(args, builds[build], folder, config), None
        except (RuntimeError, OSError, ValueError, KeyError) as problem:
            result, error = roamer.read_log(folder / "run.log"), str(problem)
        return result, error, time.time() - started

    totals = {build: [0, 0] for build in builds}  # passed, judged
    results, failed = {}, 0
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as pool:
        for (build, job, maps, job_walks), (result, error, seconds) in zip(runs, pool.map(execute, runs)):
            print(f"{build} {job}:")
            if job in AQUA_JOBS:
                problems, count = judge_aqua(build, result, AQUA_JOBS[job], water_tables, ids, names)
            else:
                problems = judge(build, result, maps, job_walks, tables, ids, names)
                count = check_count(maps, job_walks)
            totals[build][0] += max(0, count - len(problems))
            totals[build][1] += count
            if error:
                problems.insert(0, error)
            results[build, job] = result
            failed += bool(problems)
            verdict = "FAIL: " + "; ".join(problems[:6]) if problems else "PASS"
            print(f"  {build} {job}: {verdict} ({count} checks, {seconds:.0f}s)", flush=True)

    # Negative control: stock results must not satisfy EarthBrown's expectations.
    rejected, wanted = 0, 0
    aqua_rejected, aqua_wanted = 0, 0
    for (build, job), result in results.items():
        if build != "stock11":
            continue
        if job in AQUA_JOBS:
            problems, _ = judge_aqua("earthbrown", result, AQUA_JOBS[job], water_tables, ids, names, report=False)
            flagged = {p.split(":")[0] for p in problems}
            new = {f"{spot} slot {suffix}" for spot in AQUA_JOBS[job]
                   for suffix, slot, _ in slot_checks(spot) if slot in AQUA_INTENDED[SPOTS[spot][:2]]}
            aqua_wanted += len(new)
            aqua_rejected += len(new & flagged)
            if flagged != new:
                failed += 1
                print(f"control {job}: FAIL: missed {sorted(new - flagged)}, unexpected {sorted(flagged - new)}")
            continue
        problems = judge("earthbrown", result, JOBS[job], [], tables, ids, names, report=False)
        flagged = {p.split(":")[0] for p in problems}
        new = {f"{MAPS[name][0]} slot {i}" for name in JOBS[job] for i in INTENDED.get(name, {})}
        wanted += len(new)
        rejected += len(new & flagged)
        if flagged != new:
            failed += 1
            print(f"control {job}: FAIL: missed {sorted(new - flagged)}, unexpected {sorted(flagged - new)}")
    if wanted:
        print(f"control: stock judged as EarthBrown is rejected on {rejected} of {wanted} merged land slots")
    if aqua_wanted:
        print(f"control: stock judged as EarthBrown is rejected on {aqua_rejected} of {aqua_wanted} "
              f"encounters on merged Surf and fishing slots (lowest and highest level)")

    for build, (passed, total) in totals.items():
        if total:
            print(f"{build}: {passed} of {total} checks passed")
    sys.exit(f"{failed} run(s) failed" if failed else 0)


if __name__ == "__main__":
    main()
