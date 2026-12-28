"""Wild encounter availability audit for docs/earthbrown-encounter-audit.md.

    python tests/encounteraudit/run.py           check the document and the data
    python tests/encounteraudit/run.py --write   regenerate the document's tables

It reports two states of EarthBrown. The baseline is the game as first audited,
before any FireRed and LeafGreen merge: the FireRed tables plus the Altering
Cave override. Current coverage applies every EarthBrown override, and must
differ from the baseline by exactly the species in MERGED.

Standard library only. It reads source files and, when they exist, the built
ROMs. It never changes anything except the generated block of the document.

Three kinds of evidence feed the tables:
  table data     src/data/wild_encounters.json and the runtime selection rules
  tile analysis  map layouts, metatile attributes and field obstacles
  review         MILESTONES, MAP_GATE and SOURCES below, read from scripts by
                 hand. Edit these when a gate or map changes.
"""

import argparse
import hashlib
import itertools
import json
import re
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DOC = ROOT / "docs" / "earthbrown-encounter-audit.md"
BEGIN = "<!-- BEGIN GENERATED (python tests/encounteraudit/run.py --write) -->"
END = "<!-- END GENERATED -->"
CURRENT_BEGIN = "<!-- BEGIN CURRENT (python tests/encounteraudit/run.py --write) -->"
CURRENT_END = "<!-- END CURRENT -->"

# EarthBrown overrides that were already in the game at the baseline audit.
BASELINE_OVERRIDES = {("MAP_SIX_ISLAND_ALTERING_CAVE", "land_mons")}
# Species the merge batches have added since. See earthbrown-encounter-merge-plan.md.
BATCH1 = {"SANDSHREW", "BELLSPROUT", "VULPIX"}
BATCH2 = {"SANDSLASH", "WEEPINBELL", "SLOWPOKE", "SLOWBRO", "MAGMAR", "PINSIR", "MISDREAVUS",
          "SNEASEL", "MUK"}
BATCH3 = {"STARYU", "MARILL", "REMORAID", "MANTINE", "KINGLER"}  # Surf and fishing
MERGED = BATCH1 | BATCH2 | BATCH3
BATCH1_OVERRIDES = {(name, "land_mons") for name in
                    ("MAP_ROUTE4", "MAP_ROUTE7", "MAP_ROUTE8", "MAP_ROUTE24", "MAP_ROUTE25")}
# The total once every row of the merge plan is in.
TARGET = 130


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def check(condition, message):
    if not condition:
        raise SystemExit("FAIL: " + message)


# --- Reviewed progression model -------------------------------------------

# (id, name, what the player must have done, script or source evidence).
# This is one legal play order. Some neighbors can be swapped; see the document.
MILESTONES = [
    ("M01", "Pokédex and Poké Balls", "Deliver Oak's Parcel",
     "data/maps/PalletTown_ProfessorOaksLab/scripts.inc:680; data/maps/ViridianCity/scripts.inc:7"),
    ("M02", "Boulder Badge", "Beat Brock, which opens Route 3",
     "data/maps/PewterCity_Gym/scripts.inc:15-16"),
    ("M03", "S.S. Ticket", "Help Bill, which opens Route 5 and Vermilion; Old Rod available",
     "data/maps/Route25_SeaCottage/scripts.inc:104; data/maps/CeruleanCity/scripts.inc:7-14"),
    ("M04", "Cut", "HM01 from the S.S. Anne captain and the Cascade Badge; the ship leaves",
     "data/maps/SSAnne_CaptainsOffice/scripts.inc:18-21; data/scripts/field_moves.inc:4"),
    ("M05", "Silph Scope", "Clear the Rocket Hideout; Tower ghosts become catchable",
     "data/maps/RocketHideout_B4F/scripts.inc:43; src/battle_setup.c:221-231"),
    ("M06", "Poké Flute", "Free Mr. Fuji; Fuchsia, Safari Zone, Good Rod and Super Rod",
     "data/maps/LavenderTown_VolunteerPokemonHouse/scripts.inc:11; data/maps/Route12/scripts.inc:16"),
    ("M07", "Surf", "HM03 from the Safari Zone and the Soul Badge",
     "data/maps/SafariZone_SecretHouse/scripts.inc:11; src/field_control_avatar.c:605"),
    ("M08", "Marsh Badge", "Beat Sabrina; used by Route 23's guard and Rock Smash",
     "data/maps/SaffronCity_Gym/scripts.inc:17; data/scripts/field_moves.inc:62"),
    ("M09", "Tri-Pass", "Beat Blaine and sail with Bill to Islands 1-3; HM06 Rock Smash",
     "data/maps/CinnabarIsland_Gym/scripts.inc:59-61; data/maps/OneIsland_PokemonCenter_1F/scripts.inc:109"),
    ("M10", "Earth Badge", "Beat Giovanni and enter Victory Road",
     "data/maps/ViridianCity_Gym/scripts.inc:20; Route23_EventScript_EarthBadgeGuardTrigger"),
    ("M11", "National Dex", "Hall of Fame, 60 species caught, One Island visited",
     "data/maps/PalletTown_ProfessorOaksLab/scripts.inc:907-908"),
    ("M12", "Rainbow Pass", "Deliver the Ruby to Celio; Islands 4-7",
     "data/maps/OneIsland_PokemonCenter_1F/scripts.inc:323"),
    ("M13", "Tanoby Key", "Solve the boulder puzzle in Sevault Canyon",
     "data/maps/SevenIsland_SevaultCanyon_TanobyKey/scripts.inc:128; src/wild_encounter.c:212"),
    ("M14", "Network Machine", "Deliver the Sapphire to Celio; Cerulean Cave opens",
     "data/maps/OneIsland_PokemonCenter_1F/scripts.inc:276"),
]
RANK = {m[0]: i for i, m in enumerate(MILESTONES)}

# Earliest milestone at which the map's encounters can be walked to.
MAP_GATE = [
    ("M01", r"ROUTE1|ROUTE2|ROUTE22|VIRIDIAN_FOREST|PALLET_TOWN|VIRIDIAN_CITY"),
    ("M02", r"ROUTE3|ROUTE4|ROUTE24|ROUTE25|CERULEAN_CITY|MT_MOON_(1F|B1F|B2F)"),
    ("M03", r"ROUTE5|ROUTE6|ROUTE11|VERMILION_CITY|DIGLETTS_CAVE_B1F|SSANNE_EXTERIOR"),
    ("M04", r"ROUTE7|ROUTE8|ROUTE9|ROUTE10|ROUTE16|CELADON_CITY|ROCK_TUNNEL_.*"),
    ("M05", r"POKEMON_TOWER_.*"),
    ("M06", r"ROUTE1[23458]|ROUTE17|FUCHSIA_CITY|SAFARI_ZONE_.*"),
    ("M07", r"ROUTE19|ROUTE20|ROUTE21_.*|SEAFOAM_.*|CINNABAR_ISLAND|POKEMON_MANSION_.*|POWER_PLANT"),
    ("M08", r"ROUTE23"),
    ("M09", r"ONE_ISLAND.*|TWO_ISLAND_CAPE_BRINK|THREE_ISLAND_(BOND_BRIDGE|BERRY_FOREST)"
            r"|MT_EMBER_(EXTERIOR|SUMMIT_PATH_.*)"),
    ("M10", r"VICTORY_ROAD_.*"),
    ("M11", r"THREE_ISLAND_PORT|MT_EMBER_RUBY_PATH_.*"),
    ("M12", r"FOUR_ISLAND.*|FIVE_ISLAND.*|SIX_ISLAND.*|SEVEN_ISLAND_(?!TANOBY_RUINS_.*CHAMBER).*"),
    ("M13", r"SEVEN_ISLAND_TANOBY_RUINS_.*_CHAMBER"),
    ("M14", r"CERULEAN_CAVE_.*"),
]

# Maps whose rods work from the shore before the rest of the map opens.
# tile_claims asserts that Route 19 can be fished without Surf.
SHORE_FISHING_GATE = {"MAP_ROUTE19": "M06"}

# Extra requirement shown next to a location.
MAP_NOTES = [
    (r"ROUTE1[78]", "Bicycle"),
    (r"ROUTE16", "Cut; grass east of Snorlax"),
    (r"SAFARI_ZONE_.*", "Safari Zone fee"),
    (r"MT_EMBER_EXTERIOR", "Strength from Kindle Road"),
    (r"VICTORY_ROAD_.*", "Strength"),
    (r"ONE_ISLAND_(KINDLE_ROAD|TREASURE_BEACH)", "Surf"),
    (r"THREE_ISLAND_PORT", "via Dunsparce Tunnel"),
    (r"SIX_ISLAND_ALTERING_CAVE", "Surf via Pattern Bush"),
    (r"SSANNE_EXTERIOR", "before the ship leaves"),
]

# Method: (table field, slot range, earliest milestone for the method itself)
METHODS = {
    "Walk": ("land_mons", None, "M01"),
    "Surf": ("water_mons", None, "M07"),
    "Old Rod": ("fishing_mons", (0, 2), "M03"),
    "Good Rod": ("fishing_mons", (2, 5), "M06"),
    "Super Rod": ("fishing_mons", (5, 10), "M06"),
    "Rock Smash": ("rock_smash_mons", None, "M09"),
}

# Non-wild routes in the FireRed build. (species, how, file that proves it)
M = "data/maps/"
SOURCES = [
    ("BULBASAUR", "Starter (one of three per save)", M + "PalletTown_ProfessorOaksLab/scripts.inc"),
    ("CHARMANDER", "Starter (one of three per save)", M + "PalletTown_ProfessorOaksLab/scripts.inc"),
    ("SQUIRTLE", "Starter (one of three per save)", M + "PalletTown_ProfessorOaksLab/scripts.inc"),
    ("OMANYTE", "Helix Fossil (Helix or Dome per save)", M + "CinnabarIsland_PokemonLab_ExperimentRoom/scripts.inc"),
    ("KABUTO", "Dome Fossil (Helix or Dome per save)", M + "CinnabarIsland_PokemonLab_ExperimentRoom/scripts.inc"),
    ("AERODACTYL", "Old Amber revival", M + "CinnabarIsland_PokemonLab_ExperimentRoom/scripts.inc"),
    ("HITMONLEE", "Saffron Dojo gift (one of two)", M + "SaffronCity_Dojo/scripts.inc"),
    ("HITMONCHAN", "Saffron Dojo gift (one of two)", M + "SaffronCity_Dojo/scripts.inc"),
    ("EEVEE", "Celadon Mansion gift", M + "CeladonCity_Condominiums_RoofRoom/scripts.inc"),
    ("LAPRAS", "Silph Co. gift", M + "SilphCo_7F/scripts.inc"),
    ("MAGIKARP", "Route 4 Pokémon Center salesman", M + "Route4_PokemonCenter_1F/scripts.inc"),
    ("TOGEPI", "Water Labyrinth Egg", M + "FiveIsland_WaterLabyrinth/scripts.inc"),
    ("ABRA", "Game Corner prize", M + "CeladonCity_GameCorner_PrizeRoom/scripts.inc"),
    ("CLEFAIRY", "Game Corner prize", M + "CeladonCity_GameCorner_PrizeRoom/scripts.inc"),
    ("DRATINI", "Game Corner prize", M + "CeladonCity_GameCorner_PrizeRoom/scripts.inc"),
    ("SCYTHER", "Game Corner prize", M + "CeladonCity_GameCorner_PrizeRoom/scripts.inc"),
    ("PORYGON", "Game Corner prize", M + "CeladonCity_GameCorner_PrizeRoom/scripts.inc"),
    ("MR_MIME", "In-game trade for Abra, Route 2", M + "Route2_House/scripts.inc"),
    ("JYNX", "In-game trade for Poliwhirl, Cerulean City", M + "CeruleanCity_House3/scripts.inc"),
    ("NIDORAN_F", "In-game trade for Nidoran♂, Underground Path", M + "UndergroundPath_NorthEntrance/scripts.inc"),
    ("FARFETCHD", "In-game trade for Spearow, Vermilion City", M + "VermilionCity_House2/scripts.inc"),
    ("NIDORINA", "In-game trade for Nidorino, Route 11", M + "Route11_EastEntrance_2F/scripts.inc"),
    ("LICKITUNG", "In-game trade for Golduck, Route 18", M + "Route18_EastEntrance_2F/scripts.inc"),
    ("ELECTRODE", "In-game trade for Raichu, Cinnabar Lab; two Power Plant statics",
     M + "CinnabarIsland_PokemonLab_Lounge/scripts.inc"),
    ("TANGELA", "In-game trade for Venonat, Cinnabar Lab", M + "CinnabarIsland_PokemonLab_Lounge/scripts.inc"),
    ("SEEL", "In-game trade for Ponyta, Cinnabar Lab", M + "CinnabarIsland_PokemonLab_ExperimentRoom/scripts.inc"),
    ("SNORLAX", "Static, Routes 12 and 16", M + "Route12/scripts.inc"),
    ("HYPNO", "Static, Berry Forest", M + "ThreeIsland_BerryForest/scripts.inc"),
    ("ARTICUNO", "Static legendary, Seafoam Islands", M + "SeafoamIslands_B4F/scripts.inc"),
    ("ZAPDOS", "Static legendary, Power Plant", M + "PowerPlant/scripts.inc"),
    ("MOLTRES", "Static legendary, Mt. Ember", M + "MtEmber_Summit/scripts.inc"),
    ("MEWTWO", "Static legendary, Cerulean Cave", M + "CeruleanCave_B1F/scripts.inc"),
    ("LUGIA", "Static legendary, Navel Rock (Mystic Ticket)", M + "NavelRock_Base/scripts.inc"),
    ("HO_OH", "Static legendary, Navel Rock (Mystic Ticket)", M + "NavelRock_Summit/scripts.inc"),
    ("DEOXYS", "Static legendary, Birth Island (Aurora Ticket)", M + "BirthIsland_Exterior/scripts.inc"),
    ("RAIKOU", "Roamer (one per save, picked by starter)", "src/roamer.c"),
    ("ENTEI", "Roamer (one per save, picked by starter)", "src/roamer.c"),
    ("SUICUNE", "Roamer (one per save, picked by starter)", "src/roamer.c"),
]


# --- Constants and names ---------------------------------------------------

def parse_constants():
    species = {}
    for name, value in re.findall(r"#define SPECIES_(\w+)\s+(\d+)\s*$",
                                  read("include/constants/species.h"), re.M):
        species[int(value)] = name
    enum = re.search(r"enum \{(.*?)\};", read("include/constants/pokedex.h"), re.S).group(1)
    dex = {n: i for i, n in enumerate(re.findall(r"NATIONAL_DEX_(\w+)", enum))}
    maps = {}
    for name, num, group in re.findall(r"#define MAP_(\w+)\s+\((\d+) \| \((\d+) << 8\)\)",
                                       read("include/constants/map_groups.h")):
        maps[(int(group), int(num))] = "MAP_" + name
    return species, dex, maps


SPECIES_BY_ID, DEX, MAP_BY_ID = parse_constants()

SPECIAL_NAMES = {"NIDORAN_F": "Nidoran♀", "NIDORAN_M": "Nidoran♂", "MR_MIME": "Mr. Mime",
                 "FARFETCHD": "Farfetch'd", "HO_OH": "Ho-Oh"}


def pretty(species):
    return SPECIAL_NAMES.get(species, species.title())


def dex_key(species):
    return DEX[species]


def map_name(map_id):
    words = map_id.replace("MAP_", "").split("_")
    out = []
    for word in words:
        if re.fullmatch(r"B?\d+F", word):
            out.append(word)
        elif word == "SSANNE":
            out.append("S.S. Anne")
        elif word == "MT":
            out.append("Mt.")
        else:
            out.append(re.sub(r"(\D)(\d+)$", r"\1 \2", word.title()))
    name = " ".join(out)
    name = re.sub(r"^(One|Two|Three|Four|Five|Six|Seven) Island (?=.)", r"\1 Island: ", name)
    name = name.replace("Digletts", "Diglett's").replace("Pokemon", "Pokémon")
    return name


def compress(map_ids):
    """'Mt. Moon 1F, B1F, B2F' instead of three full names."""
    groups = {}
    chambers = [m for m in map_ids if m.endswith("_CHAMBER")]
    for map_id in map_ids:
        name = map_name(map_id)
        if len(chambers) > 1 and map_id in chambers:
            groups.setdefault("Seven Island: Tanoby Ruins, %d chambers" % len(chambers), [])
            continue
        match = re.match(r"(.*?) (B?\d+F.*|Room \d+)$", name)
        if match:
            groups.setdefault(match.group(1), []).append(match.group(2))
        else:
            groups.setdefault(name, [])
    parts = []
    for base, floors in groups.items():
        if floors and all(f.startswith("Room ") for f in floors) and len(floors) > 2:
            parts.append("%s Rooms %s-%s" % (base, floors[0][5:], floors[-1][5:]))
        elif floors:
            joiner = ", " if any(" " in f for f in floors) else "/"
            parts.append("%s %s" % (base, joiner.join(floors)))
        else:
            parts.append(base)
    return ", ".join(parts)


def map_gate(map_id):
    short = map_id.replace("MAP_", "")
    found = [gate for gate, pattern in MAP_GATE if re.fullmatch(pattern, short)]
    check(len(found) == 1, "%s needs exactly one MAP_GATE entry, got %s" % (map_id, found))
    return found[0]


def table_gate(map_id, method):
    """Earliest milestone at which this map's method can produce an encounter."""
    where = map_gate(map_id)
    if method.endswith("Rod"):
        where = SHORE_FISHING_GATE.get(map_id, where)
    return max(where, METHODS[method][2], key=RANK.get)


def map_note(map_id):
    short = map_id.replace("MAP_", "")
    for pattern, note in MAP_NOTES:
        if re.fullmatch(pattern, short):
            return note
    return ""


# --- Encounter tables ------------------------------------------------------

def load_tables():
    group = json.loads(read("src/data/wild_encounters.json"))["wild_encounter_groups"][0]
    rates = {f["type"]: f for f in group["fields"]}
    groups = rates["fishing_mons"]["groups"]
    for method, key in (("Old Rod", "old_rod"), ("Good Rod", "good_rod"), ("Super Rod", "super_rod")):
        lo, hi = METHODS[method][1]
        check(groups[key] == list(range(lo, hi)), "fishing slot groups changed")
    return group["encounters"]


def override(entry, field, earthbrown):
    """The table the given build compiles for one field of one entry.

    earthbrown is False for retail, True for current EarthBrown, or a set of the
    (map, field) overrides that apply.
    """
    use = earthbrown if isinstance(earthbrown, bool) else (entry["map"], field) in earthbrown
    if use and "earthbrown_" + field in entry:
        return entry["earthbrown_" + field]
    return entry[field]


def build(encounters, version, earthbrown=False):
    """Return (effective, unselected). Each row is (map, method, species, lo, hi).

    The game uses the first header for a map. Later headers are only reached by
    retail's VAR_ALTERING_CAVE_WILD_SET, which no offline event ever sets.
    """
    effective, unselected, seen = [], [], set()
    for entry in encounters:
        if not entry["base_label"].endswith(version):
            continue
        map_id = entry["map"]
        target = unselected if map_id in seen else effective
        if map_id in seen:
            check(map_id == "MAP_SIX_ISLAND_ALTERING_CAVE", "unexpected second table for " + map_id)
        seen.add(map_id)
        for method, (field, slots, _) in METHODS.items():
            if field not in entry:
                continue
            mons = override(entry, field, earthbrown)["mons"]
            if slots:
                mons = mons[slots[0]:slots[1]]
            merged = {}
            for mon in mons:
                name = mon["species"].replace("SPECIES_", "")
                lo, hi = sorted((mon["min_level"], mon["max_level"]))
                old = merged.get(name, (lo, hi))
                merged[name] = (min(lo, old[0]), max(hi, old[1]))
            target.extend((map_id, method, n, lo, hi) for n, (lo, hi) in merged.items())
    return effective, unselected


# --- Tile analysis ---------------------------------------------------------

SURFABLE = {"MB_POND_WATER", "MB_FAST_WATER", "MB_DEEP_WATER", "MB_WATERFALL", "MB_OCEAN_WATER",
            "MB_UNUSED_WATER", "MB_CYCLING_ROAD_WATER", "MB_EASTWARD_CURRENT", "MB_WESTWARD_CURRENT",
            "MB_NORTHWARD_CURRENT", "MB_SOUTHWARD_CURRENT"}
OBSTACLES = {"OBJ_EVENT_GFX_CUT_TREE": "cut", "OBJ_EVENT_GFX_ROCK_SMASH_ROCK": "smash",
             "OBJ_EVENT_GFX_PUSHABLE_BOULDER": "strength", "OBJ_EVENT_GFX_SNORLAX": "flute"}
STEPS = ((0, 1, "SOUTH"), (0, -1, "NORTH"), (1, 0, "EAST"), (-1, 0, "WEST"))


class World:
    def __init__(self):
        layouts = json.loads(read("data/layouts/layouts.json"))["layouts"]
        self.layouts = {l["id"]: l for l in layouts if "id" in l}
        self.maps = {}
        for path in (ROOT / "data" / "maps").glob("*/map.json"):
            data = json.loads(path.read_text(encoding="utf-8"))
            self.maps[data["id"]] = data
        files = dict(re.findall(r'(gMetatileAttributes_\w+)\[\]\s*=\s*INCBIN_U32\("([^"]+)"',
                                read("src/data/tilesets/metatiles.h")))
        self.attributes = {}
        for name, body in re.findall(r"const struct Tileset (gTileset_\w+)\s*=\s*\{(.*?)\};",
                                     read("src/data/tilesets/headers.h"), re.S):
            symbol = re.search(r"\.metatileAttributes\s*=\s*(\w+)", body).group(1)
            raw = (ROOT / files[symbol]).read_bytes()
            self.attributes[name] = struct.unpack("<%dI" % (len(raw) // 4), raw)
        self.behaviors = {int(v, 0): n for n, v in re.findall(
            r"#define (MB_\w+)\s+(0x[0-9A-Fa-f]+|\d+)", read("include/constants/metatile_behaviors.h"))}

    def load(self, map_id, layout_id=None):
        data = self.maps[map_id]
        layout = self.layouts[layout_id or data["layout"]]
        raw = (ROOT / layout["blockdata_filepath"]).read_bytes()
        cells = struct.unpack("<%dH" % (len(raw) // 2), raw)
        primary = self.attributes[layout["primary_tileset"]]
        secondary = self.attributes[layout["secondary_tileset"]]
        tiles = {}
        for index, cell in enumerate(cells):
            metatile = cell & 0x3FF
            if metatile < 640:
                attr = primary[metatile]
            else:
                attr = secondary[metatile - 640] if metatile - 640 < len(secondary) else 0
            tiles[(index % layout["width"], index // layout["width"])] = (
                (cell >> 10) & 3, cell >> 12, (attr >> 24) & 7,
                self.behaviors.get(attr & 0x1FF, "?"))
        return data, layout, tiles

    def encounter_tiles(self, map_id, method):
        data, _, tiles = self.load(map_id)
        if method == "Walk":
            return [p for p, t in tiles.items() if t[2] == 1 and not t[0]]
        if method == "Surf":
            return [p for p, t in tiles.items() if t[2] == 2 and not t[0]]
        if method == "Rock Smash":
            return [(o["x"], o["y"]) for o in data.get("object_events", [])
                    if o.get("graphics_id") == "OBJ_EVENT_GFX_ROCK_SMASH_ROCK"]
        return [p for p, t in tiles.items() if t[3] in SURFABLE and t[3] != "MB_WATERFALL"]

    def entry(self, map_id, key):
        """Start tiles for a warp number or a connection direction."""
        data, layout, _ = self.load(map_id)
        if isinstance(key, int):
            warp = data["warp_events"][key]
            return [(warp["x"], warp["y"])]
        link = next(c for c in data["connections"] if c["direction"] == key)
        other = self.layouts[self.maps[link["map"]]["layout"]]
        offset = link["offset"]
        if key in ("up", "down"):
            y = 0 if key == "up" else layout["height"] - 1
            return [(x, y) for x in range(max(0, offset), min(layout["width"], offset + other["width"]))]
        x = 0 if key == "left" else layout["width"] - 1
        return [(x, y) for y in range(max(0, offset), min(layout["height"], offset + other["height"]))]

    def reachable(self, map_id, key, moves, layout_id=None):
        """Tiles walkable from one entrance. NPCs are ignored."""
        data, _, tiles = self.load(map_id, layout_id)
        blocked = {(o["x"], o["y"]): OBSTACLES[o["graphics_id"]]
                   for o in data.get("object_events", []) if o.get("graphics_id") in OBSTACLES}
        seen, todo = set(), []

        def push(pos, z):
            if (pos, z) not in seen:
                seen.add((pos, z))
                todo.append((pos, z))

        for x, y in self.entry(map_id, key):
            near = [(x, y)]
            if tiles[(x, y)][0]:
                near = [(x + dx, y + dy) for dx, dy, _ in STEPS]
            for pos in near:
                t = tiles.get(pos)
                if t and not t[0] and (t[3] not in SURFABLE or "surf" in moves):
                    push(pos, 0 if t[1] == 15 else t[1])
        while todo:
            (x, y), z = todo.pop()
            here = tiles[(x, y)]
            for dx, dy, way in STEPS:
                pos = (x + dx, y + dy)
                there = tiles.get(pos)
                if there is None:
                    continue
                if there[3] == "MB_JUMP_" + way:
                    pos = (pos[0] + dx, pos[1] + dy)
                    there = tiles.get(pos)
                    if there and not there[0]:
                        push(pos, z if there[1] == 15 else there[1])
                    continue
                if there[0] or (pos in blocked and blocked[pos] not in moves):
                    continue
                water, was_water = there[3] in SURFABLE, here[3] in SURFABLE
                if water and "surf" not in moves:
                    continue
                if z != 0 and there[1] not in (0, 15) and there[1] != z and water == was_water:
                    continue
                push(pos, z if there[1] == 15 else there[1])
        return {pos for pos, _ in seen}


def tile_claims(world):
    """Assert the map facts the gate model depends on."""
    def grass(map_id, key, moves):
        return bool(set(world.encounter_tiles(map_id, "Walk")) & world.reachable(map_id, key, moves))

    check(grass("MAP_ROUTE16", "right", {"cut"}), "Route 16 grass should need only Cut")
    check(not grass("MAP_ROUTE16", "right", set()), "Route 16 grass should need Cut")
    # Route 19's beach is reached from Fuchsia and faces the water.
    water = set(world.encounter_tiles("MAP_ROUTE19", "Super Rod"))
    beach = world.reachable("MAP_ROUTE19", "up", set())
    check(any((x + dx, y + dy) in water for x, y in beach for dx, dy, _ in STEPS),
          "Route 19 should be fishable from the shore without Surf")
    outcast = "MAP_SIX_ISLAND_OUTCAST_ISLAND"
    check((world.entry(outcast, 0)[0][0], world.entry(outcast, 0)[0][1] + 1)
          in world.reachable(outcast, "down", {"surf"}), "Altering Cave should be reachable by Surf")
    tunnel = "MAP_THREE_ISLAND_DUNSPARCE_TUNNEL"
    wx, wy = world.entry(tunnel, 1)[0]
    for suffix, expected in (("", False), ("_DUG_OUT", True)):
        area = world.reachable(tunnel, 0, set(), "LAYOUT_THREE_ISLAND_DUNSPARCE_TUNNEL" + suffix)
        got = any((wx + dx, wy + dy) in area for dx, dy, _ in STEPS)
        check(got == expected, "Dunsparce Tunnel should open only with the dug-out layout")


def unreachable_reason(world, map_id, method):
    """Why a table entry can never produce an encounter, or None."""
    if not world.encounter_tiles(map_id, method):
        return "no encounter tile on the map"
    gate = table_gate(map_id, method)
    if map_id == "MAP_SSANNE_EXTERIOR" and RANK[gate] >= RANK["M04"]:
        return "the ship has left before this method is obtainable"
    return None


# --- Availability ----------------------------------------------------------

class Availability:
    def __init__(self, world, rows):
        self.live, self.dead = [], []
        for row in rows:
            reason = unreachable_reason(world, row[0], row[1])
            if reason:
                self.dead.append(row + (reason,))
            else:
                self.live.append(row)
        self.species = {r[2] for r in self.live}

    def gate(self, row):
        return table_gate(row[0], row[1])

    def earliest(self, species):
        rows = [r for r in self.live if r[2] == species]
        best = min((self.gate(r) for r in rows), key=RANK.get)
        return best, [r for r in rows if self.gate(r) == best]


def describe(rows):
    """Group rows by method, level range and requirement."""
    groups = {}
    for map_id, method, _, lo, hi in (r[:5] for r in rows):
        level = "Lv %d" % lo if lo == hi else "Lv %d-%d" % (lo, hi)
        groups.setdefault((method, level, map_note(map_id)), []).append(map_id)
    parts = []
    order = list(METHODS)
    for (method, level, note), maps in sorted(groups.items(), key=lambda g: order.index(g[0][0])):
        text = "%s %s: %s" % (method, level, compress(maps))
        if note:
            text += " (%s)" % note
        parts.append(text)
    return "; ".join(parts)


# --- Non-wild routes -------------------------------------------------------

def parse_evolutions():
    body = read("src/data/pokemon/evolution.h")
    evolutions = []
    for chunk in body.split("[SPECIES_")[1:]:
        source = chunk.split("]")[0]
        for method, param, target in re.findall(r"(EVO_\w+),\s*(\w+),\s*SPECIES_(\w+)", chunk):
            evolutions.append((source, method, param, target))
    return evolutions


NOT_ON_ONE_SAVE = {"EVO_TRADE", "EVO_TRADE_ITEM", "EVO_FRIENDSHIP_DAY", "EVO_FRIENDSHIP_NIGHT"}
BABIES = {"PICHU", "CLEFFA", "IGGLYBUFF", "TOGEPI", "TYROGUE", "SMOOCHUM", "ELEKID", "MAGBY"}


def closure(wild, evolutions):
    """Species reachable from wild or SOURCES by evolution or breeding.

    Choices such as starters and fossils are all included, so this is an upper
    bound on what one save can hold.
    """
    route = {s: "wild" for s in wild}
    for species, how, _ in SOURCES:
        route.setdefault(species, how)
    changed = True
    while changed:
        changed = False
        for source, method, _, target in evolutions:
            if method in NOT_ON_ONE_SAVE:
                continue
            if source in route and target not in route:
                route[target] = "Evolve " + pretty(source)
                changed = True
            if source in BABIES and target in route and source not in route:
                route[source] = "Breed " + pretty(target)
                changed = True
    return route


# --- ROM comparison --------------------------------------------------------

# table field: (position in WildPokemonHeader, number of slots)
FIELDS = {"land_mons": (0, 12), "water_mons": (1, 5), "rock_smash_mons": (2, 5), "fishing_mons": (3, 10)}


def json_slots(encounters, version, earthbrown=False):
    """{(map, field): (rate, [(min, max, species)])} for the selected tables."""
    tables, seen = {}, set()
    for entry in encounters:
        if not entry["base_label"].endswith(version) or entry["map"] in seen:
            continue
        seen.add(entry["map"])
        for field in FIELDS:
            if field in entry:
                mons = override(entry, field, earthbrown)["mons"]
                tables[entry["map"], field] = (entry[field]["encounter_rate"], [
                    (m["min_level"], m["max_level"], m["species"].replace("SPECIES_", "")) for m in mons])
    return tables


def rom_slots(stem):
    """The same, read out of the linked gWildMonHeaders."""
    rom_path, map_path = ROOT / (stem + ".gba"), ROOT / (stem + ".map")
    if not (rom_path.exists() and map_path.exists()):
        return None
    rom = rom_path.read_bytes()
    address = int(re.search(r"(0x[0-9a-f]+)\s+gWildMonHeaders\b", map_path.read_text()).group(1), 16)
    offset = address - 0x08000000
    tables, seen = {}, set()
    for index in itertools.count():
        header = struct.unpack_from("<BBxx4I", rom, offset + 20 * index)
        key = header[:2]
        if key == (0xFF, 0xFF):
            break
        map_id = MAP_BY_ID[key]
        if map_id in seen:
            continue
        seen.add(map_id)
        for field, (position, size) in FIELDS.items():
            pointer = header[2 + position]
            if not pointer:
                continue
            rate, table = struct.unpack_from("<B3xI", rom, pointer - 0x08000000)
            slots = [struct.unpack_from("<BBH", rom, table - 0x08000000 + 4 * i) for i in range(size)]
            tables[map_id, field] = (rate, [(a, b, SPECIES_BY_ID[species]) for a, b, species in slots])
    return tables


def compare_roms(expected):
    results = []
    for stem, key in (("pokeearthbrown", "eb"), ("pokefirered_rev1", "fr")):
        tables = rom_slots(stem)
        if tables is None:
            results.append("%s.gba: not built, skipped" % stem)
            continue
        wrong = sorted(k for k in set(tables) | set(expected[key]) if tables.get(k) != expected[key].get(k))
        check(not wrong, "%s.gba tables differ from the JSON: %s" % (stem, wrong[:5]))
        if stem == "pokefirered_rev1":
            digest = hashlib.sha1((ROOT / (stem + ".gba")).read_bytes()).hexdigest()
            check(digest == read("firered_rev1.sha1").split()[0], "pokefirered_rev1.gba is not retail")
        results.append("%s.gba: %d selected tables match the JSON slot for slot" % (stem, len(tables)))
    return results


# --- Unown -----------------------------------------------------------------

def unown_chambers():
    body = re.search(r"sUnownLetterSlots\[\]\[LAND_WILD_COUNT\] = \{(.*?)\n\};",
                     read("src/wild_encounter.c"), re.S).group(1)
    rows = [[int(v) for v in r.split(",")] for r in re.findall(r"\{([\d ,]+)\}", body)]
    first = next(k for k, v in MAP_BY_ID.items() if v == "MAP_SEVEN_ISLAND_TANOBY_RUINS_MONEAN_CHAMBER")
    letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ!?"
    result = []
    for index, row in enumerate(rows):
        map_id = MAP_BY_ID[(first[0], first[1] + index)]
        check(map_id.endswith("_CHAMBER"), "chamber order changed")
        result.append((map_id, [letters[v] for v in dict.fromkeys(row)]))
    check({l for _, ls in result for l in ls} == set(letters), "not all 28 Unown forms are covered")
    return result


# --- Document --------------------------------------------------------------

def table(header, rows):
    out = ["| " + " | ".join(header) + " |", "|" + " --- |" * len(header)]
    out += ["| " + " | ".join(str(c) for c in row) + " |" for row in rows]
    return "\n".join(out)


def generate():
    encounters = load_tables()
    world = World()
    fr_rows, fr_extra = build(encounters, "FireRed")
    lg_rows, lg_extra = build(encounters, "LeafGreen")
    # Everything below but the current-coverage section describes the baseline.
    eb_rows, eb_extra = build(encounters, "FireRed", earthbrown=BASELINE_OVERRIDES)
    fr, lg, eb = (Availability(world, r) for r in (fr_rows, lg_rows, eb_rows))
    tile_claims(world)

    def names(rows):
        return {r[2] for r in rows}

    union = fr.species | lg.species
    data = {"fr": names(fr_rows + fr_extra), "lg": names(lg_rows + lg_extra),
            "eb": names(eb_rows + eb_extra)}
    data_union = data["fr"] | data["lg"]
    event_only = data_union - union
    missing = union - eb.species
    every = sorted(data_union | eb.species, key=dex_key)

    # Reconciliation. These are facts about the current tree, not guesses.
    check(not (eb.species - data_union), "EarthBrown has a species outside the retail tables")
    check(event_only <= eb.species, "an event-only Altering Cave species is missing from EarthBrown")
    check(len(every) == len(data_union), "species rows do not match the data union")
    check(len(eb.species) + len(missing) == len(data_union), "available + missing != union")
    check(names(eb_rows + eb_extra) == eb.species, "an EarthBrown species exists only in unusable entries")
    check(names(fr_rows) == fr.species and names(lg_rows) == lg.species,
          "a retail species exists only in unreachable entries")

    # Representative cases.
    def first(species):
        gate, rows = eb.earliest(species)
        return gate, {(r[0].replace("MAP_", ""), r[1]) for r in rows}

    check("GROWLITHE" in eb.species and "VULPIX" in missing, "version exclusive case")
    check(first("POLIWAG")[0] != "M01", "rod case: Poliwag is not a starting species")
    check(first("HORSEA")[0] == "M06" and all(m.endswith("Rod") for _, m in first("HORSEA")[1]),
          "rod case: Horsea should need a Good or Super Rod")
    check(first("CHANSEY") == ("M06", {("SAFARI_ZONE_" + a, "Walk") for a in ("CENTER", "EAST", "NORTH", "WEST")
                                       if any(r[2] == "CHANSEY" and r[0].endswith(a) for r in eb.live)}),
          "Safari Zone case")
    check(first("DUNSPARCE") == ("M11", {("THREE_ISLAND_PORT", "Walk")}), "Sevii gate case")
    check(first("UNOWN")[0] == "M13", "Tanoby case")
    check(first("MAREEP") == ("M12", {("SIX_ISLAND_ALTERING_CAVE", "Walk")}), "Altering Cave case")
    # Route 23's water opens earlier than M08; that must not change any answer.
    route23 = {r[2] for r in eb.live if r[0] == "MAP_ROUTE23" and r[1] != "Walk"}
    for species in route23:
        rod_gate = min((max("M04", METHODS[r[1]][2], key=RANK.get) for r in eb.live
                        if r[0] == "MAP_ROUTE23" and r[2] == species and r[1] != "Walk"), key=RANK.get)
        check(RANK[eb.earliest(species)[0]] <= RANK[rod_gate], "Route 23 gate affects " + species)

    evolutions = parse_evolutions()
    trades = read("src/data/ingame_trades.h")
    for species, how, path in SOURCES:
        text = read(path)
        if how.startswith("In-game trade"):
            check("INGAME_TRADE_" in text and re.search(r"\.species = SPECIES_%s\b" % species, trades),
                  "no %s trade via %s" % (species, path))
        elif path != "src/roamer.c":
            check("SPECIES_" + species in text, "%s not found in %s" % (species, path))
    route = closure(eb.species, evolutions)
    check(missing & set(route) == {"KINGLER", "MUK"}, "non-wild routes to missing species changed")
    knock_on = set(closure(eb.species | missing, evolutions)) - set(route) - missing

    def retail(species):
        if species in event_only:
            return "Event only (FR, LG)"
        have = [v for v, a in (("FR", fr), ("LG", lg)) if species in a.species]
        return ", ".join(have)

    out = []
    out.append("### Counts\n")
    rows = [
        ["Table data: every encounter table, including all nine Altering Cave sets",
         len(data["fr"]), len(data["lg"]), len(data_union), len(data["eb"])],
        ["**Normal offline play**: selected tables, reachable entries only",
         len(fr.species), len(lg.species), len(union), len(eb.species)],
    ]
    out.append(table(["Counting rule", "FireRed", "LeafGreen", "Retail union", "EarthBrown"], rows))
    out.append("\nShared offline species: %d. FireRed only: %d. LeafGreen only: %d. "
               "Event-only Altering Cave species: %d. Missing from EarthBrown: %d."
               % (len(fr.species & lg.species), len(fr.species - lg.species),
                  len(lg.species - fr.species), len(event_only), len(missing)))

    rows = []
    for method in METHODS:
        sets = [{r[2] for r in a.live if r[1] == method} for a in (fr, lg, eb)]
        rows.append([method, len(sets[0]), len(sets[1]), len(sets[0] | sets[1]), len(sets[2])])
    sets = [{r[2] for r in a.live if "SAFARI_ZONE" in r[0]} for a in (fr, lg, eb)]
    rows.append(["Safari Zone (all methods)", len(sets[0]), len(sets[1]), len(sets[0] | sets[1]), len(sets[2])])
    out.append("\nSpecies per method, normal offline play. A species can appear in several rows.\n")
    out.append(table(["Method", "FireRed", "LeafGreen", "Retail union", "EarthBrown"], rows))

    out.append("\n### Progression gates\n")
    out.append(table(["ID", "Gate", "Player requirement", "Source reviewed"], MILESTONES))

    out.append("\n### Missing from EarthBrown\n")
    out.append("All %d are confirmed omissions: no EarthBrown table of any kind holds them. "
               "The source column lists every LeafGreen location.\n" % len(missing))
    rows = []
    for species in sorted(missing, key=dex_key):
        gate, _ = lg.earliest(species)
        every_place = [r for r in lg.live if r[2] == species]
        other = route.get(species, "None on one save")
        if species == "PINSIR":
            other = "None on one save (LeafGreen also sells it at the Game Corner)"
        rows.append([pretty(species), gate, describe(every_place), other])
    out.append(table(["Species", "Earliest gate", "LeafGreen wild source", "EarthBrown non-wild route"], rows))

    out.append("\nAdding the missing species would also open these evolutions or babies, which no "
               "retail wild table holds: %s." % ", ".join(pretty(s) for s in sorted(knock_on, key=dex_key)))

    out.append("\n### Entries in data that normal play cannot reach\n")
    out.append("None of these changes a count: every species here also has a reachable entry "
               "or is listed above.\n")
    grouped = {}
    for map_id, method, species, _, _, reason in eb.dead:
        grouped.setdefault((map_id, reason), {}).setdefault(method, []).append(pretty(species))
    rows = []
    for (map_id, reason), methods in grouped.items():
        entries = "; ".join("%s: %s" % (m, ", ".join(s)) for m, s in methods.items())
        rows.append([map_name(map_id), entries, reason])
    rows.append(["Six Island: Altering Cave, sets 2-9", "Walk: one species per set",
                 "linked into the EarthBrown ROM but never selected; retail needs an undistributed event"])
    out.append(table(["Map", "Entries", "Why"], rows))

    out.append("\n### Unown forms\n")
    rows = [[map_name(m), " ".join(letters)] for m, letters in unown_chambers()]
    out.append(table(["Chamber", "Forms"], rows))
    out.append("\nAll 28 forms are covered. The chambers give Unown at Lv 25 after M13.")

    out.append("\n### Obtainable without a wild encounter\n")
    out.append("Species absent from EarthBrown's wild tables that another route provides. Evolution "
               "and breeding rows follow from the sources above them and from "
               "`src/data/pokemon/evolution.h`. Starter, fossil, Dojo and roamer choices still "
               "apply, so one save cannot take every row. Breeding needs the Four Island Day Care "
               "(M12) and a compatible partner such as Ditto.\n")
    rows = []
    for species, how in sorted(route.items(), key=lambda kv: dex_key(kv[0])):
        if species not in eb.species:
            rows.append([pretty(species), how])
    out.append(table(["Species", "Route"], rows))
    blocked = {}
    for source, method, _, target in evolutions:
        if method in NOT_ON_ONE_SAVE and source in route and target not in route:
            blocked[target] = "%s (%s)" % (pretty(source), "trade" if "TRADE" in method else "time of day")
    out.append("\nNeeds another game, from a parent this save can hold: "
               + ", ".join("%s from %s" % (pretty(t), blocked[t])
                           for t in sorted(blocked, key=dex_key)) + ".")

    out.append("\n### Species table\n")
    out.append("One row per species in any retail or EarthBrown encounter table. The location column "
               "lists every route that opens at the earliest gate. Level ranges cover all of that "
               "species' slots for the method.\n")
    rows = []
    for species in every:
        if species in eb.species:
            gate, places = eb.earliest(species)
            rows.append([DEX[species], pretty(species), retail(species), "Yes", gate, describe(places)])
        else:
            rows.append([DEX[species], pretty(species), retail(species), "**No**", "—",
                         "See Missing from EarthBrown"])
    out.append(table(["Dex", "Species", "Retail wild", "EarthBrown wild", "Gate",
                      "Earliest EarthBrown location and method"], rows))

    current_block, current_count = current_coverage(world, encounters, eb, union | eb.species)
    expected = {"eb": json_slots(encounters, "FireRed", earthbrown=True),
                "fr": json_slots(encounters, "FireRed")}
    def listed(species):
        return ", ".join(pretty(s) for s in sorted(species, key=dex_key))

    summary = "\n".join([
        "baseline %d species, current %d: gained %s, lost none" % (len(eb.species), current_count, listed(MERGED)),
        "batch 2 against the %d-species first batch: gained %s, lost none, no gate later"
        % (len(eb.species) + len(BATCH1), listed(BATCH2)),
        "batch 3 against the %d-species second batch: gained %s, lost none, no gate later"
        % (len(eb.species) + len(BATCH1) + len(BATCH2), listed(BATCH3))])
    return "\n".join(out), current_block, expected, summary


def compare(before, after, expected, since):
    """Fail unless exactly the expected species are new and none got harder to reach."""
    gained, lost = after.species - before.species, before.species - after.species
    check(not lost, "species lost since %s: %s" % (since, sorted(lost)))
    check(gained == expected, "species gained since %s differ from expected: %s" % (since, sorted(gained)))
    later = [s for s in before.species if RANK[after.earliest(s)[0]] > RANK[before.earliest(s)[0]]]
    check(not later, "earliest gate moved later since %s for %s" % (since, sorted(later)))


def current_coverage(world, encounters, baseline, target):
    """Compare EarthBrown as it builds now with the baseline and the earlier batches."""
    batch1 = Availability(world, build(encounters, "FireRed",
                                       earthbrown=BASELINE_OVERRIDES | BATCH1_OVERRIDES)[0])
    # Batches 1 and 2 are every land override; batch 3 is the water and fishing ones.
    land = {(e["map"], "land_mons") for e in encounters if "earthbrown_land_mons" in e}
    batch2 = Availability(world, build(encounters, "FireRed", earthbrown=land)[0])
    rows, extra = build(encounters, "FireRed", earthbrown=True)
    now = Availability(world, rows)
    compare(baseline, batch1, BATCH1, "the baseline")
    compare(batch1, batch2, BATCH2, "the first batch")
    compare(batch2, now, BATCH3, "the second batch")
    compare(baseline, now, MERGED, "the baseline")
    gained = now.species - baseline.species
    check(len(target) == TARGET and now.species == target, "merge total changed: %d" % len(now.species))
    check({r[2] for r in rows + extra} == now.species, "a current species exists only in unusable entries")

    out = ["| Counting rule | Baseline | After batch 1 | After batch 2 | Current |", "| --- | --- | --- | --- | --- |",
           "| Species catchable in the wild, normal offline play | %d | %d | %d | %d |"
           % (len(baseline.species), len(batch1.species), len(batch2.species), len(now.species)),
           "", "Gained: %s. Lost: none. No species' earliest gate moved later. Still missing: %s."
           % (", ".join(pretty(s) for s in sorted(gained, key=dex_key)),
              ", ".join(pretty(s) for s in sorted(target - now.species, key=dex_key)) or "none"), ""]
    added = []
    for species in sorted(gained, key=dex_key):
        gate, _ = now.earliest(species)
        added.append([pretty(species), gate, describe([r for r in now.live if r[2] == species])])
    out.append(table(["Added species", "Earliest gate", "Current EarthBrown wild locations"], added))
    return "\n".join(out), len(now.species)


def replace_block(document, begin, end, block):
    check(document.count(begin) == 1 and document.count(end) == 1, "document markers missing: " + begin)
    head, rest = document.split(begin)
    return head + begin + "\n\n" + block + "\n\n" + end + rest.split(end)[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--write", action="store_true", help="regenerate the document's tables")
    args = parser.parse_args()
    block, current, expected, summary = generate()
    document = DOC.read_text(encoding="utf-8")
    updated = replace_block(document, BEGIN, END, block)
    updated = replace_block(updated, CURRENT_BEGIN, CURRENT_END, current)
    if args.write:
        DOC.write_text(updated, encoding="utf-8", newline="\n")
        print("wrote " + str(DOC.relative_to(ROOT)))
    else:
        check(updated == document, "document tables are stale; run with --write")
    print(summary)
    for line in compare_roms(expected):
        print(line)
    print("PASS")


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    main()
