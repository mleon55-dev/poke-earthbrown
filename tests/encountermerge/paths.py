"""Walking paths from a normal entrance to the encounter tiles, from the map layouts.

This is a breadth-first search over tiles that follows warps, ledges, thin ice,
Mansion switches and the field moves it is given. NPCs and items are walls. It
returns the steps as a list the mGBA harness can walk, so a path found here can
also be tried in the game.
"""
import re

STEPS = (("D", 0, 1, "SOUTH"), ("U", 0, -1, "NORTH"), ("R", 1, 0, "EAST"), ("L", -1, 0, "WEST"))


class Paths:
    def __init__(self, audit):
        self.audit = audit
        self.world = audit.World()
        source = (audit.ROOT / "data/scripts/pokemon_mansion.inc").read_text(encoding="utf-8")
        labels = (audit.ROOT / "include/constants/metatile_labels.h").read_text(encoding="utf-8")
        ids = {n: int(v, 0) for n, v in re.findall(r"#define (METATILE_PokemonMansion_\w+)\s+(\w+)", labels)}
        self.switches = {}
        for floor in ("1F", "2F", "3F", "B1F"):
            body = source.split("PokemonMansion_EventScript_PressSwitch_%s::" % floor)[1].split("return")[0]
            self.switches["MAP_POKEMON_MANSION_" + floor] = [
                (int(x), int(y), ids[m], int(c)) for x, y, m, c in
                re.findall(r"setmetatile\s+(\d+),\s*(\d+),\s*(\w+),\s*(\d)", body)]
        self.cache = {}

    def load(self, name, switch=False):
        """(map data, {pos: (collision, elevation, encounter type, behavior)})."""
        switch = switch and name in self.switches
        if (name, switch) not in self.cache:
            data, layout, tiles = self.world.load(name)
            if switch:
                tiles = dict(tiles)
                primary = self.world.attributes[layout["primary_tileset"]]
                secondary = self.world.attributes[layout["secondary_tileset"]]
                for x, y, metatile, collision in self.switches[name]:
                    attr = primary[metatile] if metatile < 640 else secondary[metatile - 640]
                    tiles[x, y] = (collision, tiles[x, y][1], (attr >> 24) & 7,
                                   self.world.behaviors.get(attr & 0x1FF, "?"))
            self.cache[name, switch] = (data, tiles)
        return self.cache[name, switch]

    def objects(self, name):
        """(walls, cut trees, boulders) from the map's object events."""
        walls, trees, boulders = set(), set(), set()
        for o in self.load(name)[0].get("object_events", []):
            kind = self.audit.OBSTACLES.get(o.get("graphics_id"))
            {"cut": trees, "strength": boulders}.get(kind, walls).add((o["x"], o["y"]))
        return walls, trees, boulders

    def water(self, tile):
        return tile[3] in self.audit.SURFABLE

    def open_tile(self, tiles, pos, moves):
        tile = tiles.get(pos)
        return bool(tile) and not tile[0] and "CURRENT" not in tile[3] and (not self.water(tile) or "surf" in moves)

    @staticmethod
    def press_to_warp(behavior):
        """The key that fires an arrow or stair warp while standing on it, or None."""
        if behavior.endswith("ARROW_WARP"):
            return {"NORTH": "U", "SOUTH": "D", "EAST": "R", "WEST": "L"}[behavior.split("_")[1]]
        if behavior.endswith("STAIR_WARP"):
            return "R" if "RIGHT" in behavior else "L"
        return None

    def arrive(self, warp, switch, moves):
        name = warp["dest_map"]
        data, tiles = self.load(name, switch)
        target = data["warp_events"][int(warp["dest_warp_id"])]
        pos = target["x"], target["y"]
        if tiles[pos][0] or tiles[pos][3] == "MB_WARP_DOOR":
            pos = pos[0], pos[1] + 1
        return (name, pos) if self.open_tile(tiles, pos, moves) else None

    def find(self, start, goal_map, goals, moves=(), maps=None, land_start=False):
        """Steps from start to any goal tile. start is (map, entrance), where the
        entrance is a warp number or the direction of a map connection.

        Returns (start position, steps, goal position), or None. A step is
        [kind, key, map, x, y]; kind is move, warp, fall, surf, cut, strength, push
        or statue. A fall step adds the tile to step back to before breaking the ice. maps limits which maps may be entered.
        land_start drops water tiles from a connection's entrance, so a path into
        water has to use Surf.
        """
        name, entrance = start
        data, tiles = self.load(name)
        if isinstance(entrance, int):
            warp = data["warp_events"][entrance]
            where = warp["x"], warp["y"]
            starts = [(where[0], where[1] + 1) if tiles[where][0] else where]
        else:
            starts = self.world.entry(name, entrance)
            if land_start:
                starts = [pos for pos in starts if not self.water(tiles[pos])]
        moves = set(moves)
        walls, _, boulders = self.objects(name)
        parents = {(name, pos, tiles[pos][1] % 15, False, frozenset(), frozenset(boulders)): None
                   for pos in starts if self.open_tile(tiles, pos, moves) and pos not in walls}
        queue = list(parents)
        for state in queue:
            name, (x, y), z, switch, cleared, boulders = state
            if name == goal_map and (x, y) in goals:
                steps = []
                while parents[state]:
                    state, step = parents[state]
                    steps.append(step)
                return state[1], self.activate_strength(steps[::-1]), (x, y)
            data, tiles = self.load(name, switch)
            here = tiles[x, y]
            walls, trees, _ = self.objects(name)
            warps = {(w["x"], w["y"]): w for w in data.get("warp_events", [])}

            def add(new, step):
                if new not in parents:
                    parents[new] = (state, step)
                    queue.append(new)

            def enter(warp, key):
                dest = warp["dest_map"]
                if dest == "MAP_DYNAMIC" or (maps is not None and dest not in maps):
                    return
                landed = self.arrive(warp, switch, moves)
                if landed:
                    dest, pos = landed
                    elevation = self.load(dest, switch)[1][pos][1]
                    add((dest, pos, elevation % 15, switch, frozenset(), frozenset(self.objects(dest)[2])),
                        ["warp", key, dest, pos[0], pos[1]])

            # Arrow and stair warps fire on a key press while standing on them.
            if (x, y) in warps:
                key = self.press_to_warp(here[3])
                if key:
                    enter(warps[x, y], key)

            # Thin ice breaks on the second visit and drops to the same tile below.
            if name == "MAP_FOUR_ISLAND_ICEFALL_CAVE_1F" and here[3] == "MB_THIN_ICE":
                below = "MAP_FOUR_ISLAND_ICEFALL_CAVE_B1F"
                if (maps is None or below in maps) and self.open_tile(self.load(below)[1], (x, y), moves):
                    for key, dx, dy, _ in STEPS:
                        back = x + dx, y + dy
                        if self.open_tile(tiles, back, moves) and "ICE" not in tiles[back][3] and back not in walls:
                            add((below, (x, y), self.load(below)[1][x, y][1] % 15, switch, frozenset(), frozenset()),
                                ["fall", key, below, x, y, back[0], back[1]])
                            break

            for key, dx, dy, way in STEPS:
                pos = x + dx, y + dy
                there = tiles.get(pos)
                if there is None:
                    continue
                # A switch statue answers only to a player facing the way its event asks.
                statue = any(o.get("script", "").endswith("Statue") and (o["x"], o["y"]) == pos
                             and o.get("player_facing_dir", "").endswith(("ANY", way))
                             for o in data.get("bg_events", []))
                if statue and name in self.switches and self.open_tile(self.load(name, not switch)[1], (x, y), moves):
                    add((name, (x, y), z, not switch, cleared, boulders), ["statue", key, name, x, y])
                if there[3] == "MB_JUMP_" + way:
                    pos = pos[0] + dx, pos[1] + dy
                    if self.open_tile(tiles, pos, moves) and pos not in walls:
                        add((name, pos, tiles[pos][1] % 15, switch, cleared, boulders),
                            ["move", key, name, pos[0], pos[1]])
                    continue
                if there[0] or "CURRENT" in there[3] or pos in walls:
                    continue
                if pos in trees and pos not in cleared:
                    if "cut" in moves:
                        add((name, (x, y), z, switch, cleared | {pos}, boulders), ["cut", key, name, x, y])
                    continue
                if pos in boulders:
                    beyond = pos[0] + dx, pos[1] + dy
                    if ("strength" in moves and self.open_tile(tiles, beyond, set())
                            and beyond not in walls | boulders | trees | set(warps)):
                        add((name, (x, y), z, switch, cleared, boulders - {pos} | {beyond}),
                            ["push", key, name, x, y])
                    continue
                water, was_water = self.water(there), self.water(here)
                if water and "surf" not in moves:
                    continue
                if z != 0 and there[1] not in (0, 15) and there[1] != z and water == was_water:
                    continue
                elevation = z if there[1] == 15 else there[1]
                if pos in warps:
                    behavior = there[3]
                    if behavior in ("MB_LADDER", "MB_FALL_WARP", "MB_WARP_DOOR", "MB_CAVE_DOOR"):
                        enter(warps[pos], key)
                        continue
                kind = "surf" if water and not was_water else "move"
                add((name, pos, elevation, switch, cleared, boulders), [kind, key, name, pos[0], pos[1]])
        return None

    @staticmethod
    def activate_strength(steps):
        """Use Strength on the first boulder of a path before pushing it."""
        for i, step in enumerate(steps):
            if step[0] == "push":
                return steps[:i] + [["strength"] + step[1:]] + steps[i:]
        return steps
