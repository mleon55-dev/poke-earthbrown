#!/usr/bin/env python3
"""Can every opening choice reach the research quest's 150 caught species?

    python tests/starterresearch/reachability.py [--list]

The route counted here is deliberately narrow, so that it holds for any save:
  1. every species EarthBrown offers in the wild, as tests/encounteraudit
     computes it from the encounter tables, map tiles and progression gates;
  2. the opening starter, kept and evolved by level;
  3. species reached from those by plain level-up evolution.
No gift, static, fossil, in-game trade, link trade, stone, friendship, breeding
or Johto content is used, and neither of Oak's two gifts.

Standard library only. It reads source files and changes nothing.
"""
import argparse
import importlib.util
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
REQUIRED = 150
STARTERS = ("BULBASAUR", "CHARMANDER", "SQUIRTLE")

spec = importlib.util.spec_from_file_location("encounter_audit", HERE.parent / "encounteraudit" / "run.py")
audit = importlib.util.module_from_spec(spec)
spec.loader.exec_module(audit)


def required_in_script():
    """The threshold the aide's script uses."""
    text = (ROOT / "data/maps/Route15_WestEntrance_1F/scripts.inc").read_text(encoding="utf-8")
    return int(re.search(r"\.equ RESEARCH_REQUIRED_CAUGHT, (\d+)", text).group(1))


def wild_species():
    world = audit.World()
    rows, _ = audit.build(audit.load_tables(), "FireRed", earthbrown=True)
    return audit.Availability(world, rows).species


def level_evolutions(start):
    """{species gained: species it evolves from} by plain level-up."""
    evolutions = [(s, t) for s, method, _, t in audit.parse_evolutions() if method == "EVO_LEVEL"]
    have, gained = set(start), {}
    changed = True
    while changed:
        changed = False
        for source, target in evolutions:
            if source in have and target not in have:
                have.add(target)
                gained[target] = source
                changed = True
    return gained


def route(starter, wild):
    """(wild, the starter if not also wild, evolutions) for one opening choice."""
    extra = [] if starter in wild else [starter]
    return sorted(wild, key=audit.dex_key), extra, level_evolutions(wild | {starter})


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--list", action="store_true", help="print the evolutions each choice uses")
    args = parser.parse_args()
    audit.check(required_in_script() == REQUIRED, "the aide's script does not require %d" % REQUIRED)
    wild = wild_species()
    audit.check(not set(STARTERS) & wild, "a starter is now wild; revisit this count")
    for starter in STARTERS:
        caught, extra, gained = route(starter, wild)
        total = len(set(caught) | set(extra) | set(gained))
        print("%-10s %d wild + %d starter + %d level-up evolutions = %d (needs %d)"
              % (audit.pretty(starter), len(caught), len(extra), len(gained), total, REQUIRED))
        audit.check(total >= REQUIRED, "%s cannot reach %d" % (audit.pretty(starter), REQUIRED))
        if args.list:
            for target in sorted(gained, key=audit.dex_key):
                print("    %s from %s" % (audit.pretty(target), audit.pretty(gained[target])))
    print("PASS")


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    main()
