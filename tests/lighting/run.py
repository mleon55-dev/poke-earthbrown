#!/usr/bin/env python3
"""Time-of-day lighting test for EarthBrown, in mGBA.

    make earthbrown
    python tests/lighting/run.py

Uses the clock test's harness (tests/clock). Each job is one mGBA process.
Most jobs run the copy of the ROM to which mGBA gives no RTC, so the game keeps
time on its frame counter; "chip" uses the virtual RTC. "reload" continues the
save that "save" made. Screenshots are left in the work directory, with a
four-period comparison in periods.png.

"race" (race_test.lua) runs a disposable copy of the ROM in which a palette
copy made while composing waits for a real VBlank (stall.s).
"""
import argparse
import importlib.util
import json
import shutil
import struct
import subprocess
import sys
import time
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.append(str(HERE.parent))
import scratch  # noqa: E402  (tests/scratch.py)
REPO = HERE.parents[1]

spec = importlib.util.spec_from_file_location("clock_run", HERE.parent / "clock" / "run.py")
clock = importlib.util.module_from_spec(spec)
spec.loader.exec_module(clock)
roamer, tickets = clock.roamer, clock.tickets

LIGHTING_SYMBOLS = """sLighting gPlttBufferFaded gPlttBufferUnfaded gPaletteFade gMapHeader
gBGTilemapBuffers1 gBGTilemapBuffers2 gBGTilemapBuffers3 FadeScreen SetWeather SetWarpDestination DoWarp
ScriptGiveMon CreateScriptedWildMon StartScriptedWildBattle BattleMainCB2 EarthBrownLighting_Update
EarthBrownLighting_Recompose gTileset_PalletTown sFieldShown Compose CpuFastSet CpuSet PaletteStruct_Run
VBlankCB_Field TransferPlttBuffer BeginNormalPaletteFade Alloc Free gHeap""".split()

MAPS = {"PALLET": "PalletTown", "VIRIDIAN": "ViridianCity", "FUCHSIA": "FuchsiaCity", "ROUTE1": "Route1",
        "FOREST": "ViridianForest", "HOUSE": "PalletTown_PlayersHouse_1F"}

# name: (ROM, phase, job whose save to continue)
JOBS = {
    "unset": ("none", "unset", None),
    "periods": ("none", "periods", None),
    "standing": ("none", "standing", None),
    "fades": ("none", "fades", None),
    "trips": ("none", "trips", None),
    "windows": ("none", "windows", None),
    "forest": ("none", "forest", None),
    "save": ("none", "save", None),
    "reload": ("none", "reload", "save"),
    "chip": ("earthbrown", "chip", None),
    "pace": ("none", "pace", None),
    "heapfull": ("none", "heapfull", None),
    "race": ("race", "race", None),
}

STALL_CONTROL = 0x0203FE00  # as in stall.s

RUNNER = "---------------------------------------------------------------------------\nlocal routine ="


def script():
    """The clock test with the lighting phases ahead of its runner."""
    base = (HERE.parent / "clock" / "clock_test.lua").read_text(encoding="utf-8")
    head, mark, tail = base.partition(RUNNER)
    assert mark, "clock_test.lua no longer has the runner where expected"
    phases = "".join((HERE / name).read_text(encoding="utf-8") for name in ("lighting_test.lua", "race_test.lua"))
    return head + phases + mark + tail


def map_numbers():
    groups = json.loads((REPO / "data/maps/map_groups.json").read_text())
    found = {name: group + 256 * number
             for group, key in enumerate(groups["group_order"])
             for number, name in enumerate(groups[key])}
    return {short: found[name] for short, name in MAPS.items()}


def function_sizes(args, rom):
    listing = subprocess.run([roamer.tool(args, "nm"), "-S", f"{rom}.elf"], check=True, capture_output=True,
                             text=True).stdout
    return {p[3]: int(p[1], 16) for p in (line.split() for line in listing.splitlines()) if len(p) == 4}


def calls(data, symbols, sizes, caller, callee):
    """Addresses of the Thumb BL instructions in caller that call callee."""
    found = []
    for address in range(symbols[caller], symbols[caller] + sizes[caller] - 2, 2):
        high, low = struct.unpack_from("<HH", data, address - 0x08000000)
        if high & 0xF800 != 0xF000 or low & 0xF800 != 0xF800:
            continue
        offset = (high & 0x7FF) << 12 | (low & 0x7FF) << 1
        if address + 4 + offset - (0x800000 if offset & 0x400000 else 0) == symbols[callee]:
            found.append(address)
    return found


def race_rom(args, work, earthbrown, base, symbols):
    """A copy of base with the stall in, and the addresses the test breaks on."""
    obj, binary = work / "stall.o", work / "stall.bin"
    subprocess.run([roamer.tool(args, "as"), "-mcpu=arm7tdmi", "-mthumb", str(HERE / "stall.s"), "-o", str(obj)],
                   check=True)
    subprocess.run([roamer.tool(args, "objcopy"), "-O", "binary", "-j", ".text", str(obj), str(binary)], check=True)
    stall, sizes = binary.read_bytes(), function_sizes(args, earthbrown)
    assert STALL_CONTROL.to_bytes(4, "little") in stall, "stall.s and STALL_CONTROL differ"
    data = bytearray(Path(f"{base}.gba").read_bytes())

    # An unused function of the palette code, close enough to Compose for a BL.
    stub = symbols["PaletteStruct_Run"]
    assert len(stall) <= sizes["PaletteStruct_Run"] and stub % 4 == 0, "no room for the stall"
    data[stub - 0x08000000:stub - 0x08000000 + len(stall)] = stall
    copies = calls(data, symbols, sizes, "Compose", "CpuFastSet")
    assert copies, "Compose makes no CpuFastSet call to stall in"
    for address in copies:
        offset = stub - (address + 4)
        assert -0x400000 <= offset < 0x400000, "the stall is out of BL range"
        struct.pack_into("<HH", data, address - 0x08000000,
                         0xF000 | (offset >> 12) & 0x7FF, 0xF800 | (offset >> 1) & 0x7FF)

    def after(caller, callee):
        found = calls(data, symbols, sizes, caller, callee)
        assert len(found) == 1, f"expected one call of {callee} in {caller}, found {len(found)}"
        return found[0] + 4

    rom = work / "race"
    rom.with_suffix(".gba").write_bytes(data)
    return str(rom), {"control": STALL_CONTROL, "transfer": after("VBlankCB_Field", "TransferPlttBuffer"),
                      "fadeCopy": after("BeginNormalPaletteFade", "CpuSet")}


def run_job(args, mgba, rom, folder, config, save, source):
    """clock.run_job, with the spliced script."""
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    path = Path(shutil.copy(f"{rom}.gba", folder / "game.gba"))
    if save:
        shutil.copy(save, path.with_suffix(".sav"))
    log, autorun = folder / "run.log", folder / "autorun.lua"
    config = dict(config, log=str(log), dir=folder.as_posix())
    autorun.write_text("local CFG = " + tickets.lua(config) + "\n" + source, encoding="utf-8")
    (mgba.parent / "qt.ini").write_text(roamer.autorun_entry(autorun))
    command = [str(mgba)]
    for option in ("videoSync=0", "audioSync=0", "mute=1", "fpsTarget=2400"):
        command += ["-C", option]
    process = clock.subprocess.Popen(command + [str(path)])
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
        raise RuntimeError(f"{reason} (see {log}){clock.measurements(result)}")
    return result


def read_rgb(path):
    """An 8-bit RGB or RGBA PNG, as mGBA writes, -> rows of RGB bytes."""
    data = path.read_bytes()
    pos, idat = 8, b""
    while pos < len(data):
        length, kind = struct.unpack_from(">I4s", data, pos)
        body = data[pos + 8:pos + 8 + length]
        if kind == b"IHDR":
            width, height, _, colour = struct.unpack_from(">IIBB", body)
        if kind == b"IDAT":
            idat += body
        pos += 12 + length
    step = {2: 3, 6: 4}[colour]
    raw, stride = zlib.decompress(idat), width * step
    rows, previous = [], bytearray(stride)
    for y in range(height):
        kind = raw[y * (stride + 1)]
        line = bytearray(raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        for i in range(stride):
            a = line[i - step] if i >= step else 0
            b = previous[i]
            c = previous[i - step] if i >= step else 0
            if kind == 1:
                line[i] = (line[i] + a) & 255
            elif kind == 2:
                line[i] = (line[i] + b) & 255
            elif kind == 3:
                line[i] = (line[i] + (a + b) // 2) & 255
            elif kind == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                line[i] = (line[i] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        previous = line
        rows.append(b"".join(bytes(line[x:x + 3]) for x in range(0, stride, step)))
    return rows


def grid(path, pictures, columns=2, scale=2, gap=4):
    """Pictures of one size side by side, enlarged."""
    images = [read_rgb(p) for p in pictures]
    width = len(images[0][0]) // 3
    blank = b"\0" * ((width * scale + gap) * 3)
    out = []
    for start in range(0, len(images), columns):
        for y in range(len(images[0])):
            line = b""
            for image in images[start:start + columns]:
                line += b"".join(image[y][x:x + 3] * scale for x in range(0, width * 3, 3)) + b"\0" * (gap * 3)
            line += blank * (columns - len(images[start:start + columns]))
            out += [line] * scale
        out += [blank * columns] * gap

    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))

    header = struct.pack(">IIBBBBB", len(out[0]) // 3, len(out), 8, 2, 0, 0, 0)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
                     + chunk(b"IDAT", zlib.compress(b"".join(b"\0" + row for row in out))) + chunk(b"IEND", b""))


def comparisons(work):
    def find(job, name):
        matches = sorted((work / job).glob(f"*-{name}.png"))
        return matches[0] if matches else None

    for output, job, names in (
        ("periods.png", "periods", [f"pallet-{p}" for p in ("morning", "day", "evening", "night")]),
        ("windows.png", "windows", [f"{s}-{p}" for s in ("viridian", "pallet-lab", "fuchsia")
                                    for p in ("day", "night")]),
    ):
        pictures = [find(job, name) for name in names]
        if all(pictures):
            grid(work / output, pictures)
            print(f"comparison: {work / output}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--mgba", default=r"C:\mGBA-0.11.0\mGBA.exe")
    parser.add_argument("--msys", default=r"C:\msys64")
    parser.add_argument("--earthbrown", default=str(REPO / "pokeearthbrown"))
    parser.add_argument("--workdir", default=str(REPO / "build" / "lighting-test"),
                        help="must be outside %%TEMP%%, or mGBA stops on a warning dialog")
    parser.add_argument("--jobs", nargs="+", choices=list(JOBS), help="default: all")
    parser.add_argument("--timeout", type=int, default=900, help="seconds per mGBA run")
    args = parser.parse_args()

    work = Path(args.workdir).resolve()
    work.mkdir(parents=True, exist_ok=True)
    copy = work / "mgba"
    if not copy.exists():
        shutil.copytree(Path(args.mgba).parent, copy)
    mgba = copy / Path(args.mgba).name

    roms = {"earthbrown": args.earthbrown, "none": clock.without_rtc(work, args.earthbrown)}
    syms, texts = clock.symbols(args, args.earthbrown, clock.SYMBOLS + clock.CLOCK_SYMBOLS + LIGHTING_SYMBOLS)
    stub, source, maps = list(roamer.build_stub(args, work)), script(), map_numbers()
    scratch.preflight("lighting", [args.earthbrown], source, stub,
                      extra=[("CONTROL", STALL_CONTROL, 8)])
    bedroom = clock.bedroom_grid()
    failed, checks, run = 0, 0, args.jobs or list(JOBS)
    race = {}
    if "race" in run:
        roms["race"], race = race_rom(args, work, args.earthbrown, roms["none"], syms)
    for name in run:
        rom, phase, previous = JOBS[name]
        started = time.time()
        try:
            save = work / previous / "game.sav" if previous else None
            if save and not save.exists():
                raise RuntimeError(f"no save to continue: {save}")
            opts = {"new": True} if not previous else {}
            if name == "chip":
                opts["rtc"] = {"seconds": clock.NOON}
            config = {"phase": phase, "opts": opts, "sym": syms, "text": texts, "grid": bedroom,
                      "stub": stub, "const": {}, "map": maps, "race": race}
            result = run_job(args, mgba, roms[rom], work / name, config, save, source)
            checks += int(result["checks"])
            verdict = f"PASS  {result['checks']:>4} checks{clock.measurements(result)}"
        except (RuntimeError, OSError, ValueError, KeyError) as error:
            failed += 1
            verdict = f"FAIL: {error}"
        print(f"{name:<10} {time.time() - started:4.0f}s  {verdict}", flush=True)

    comparisons(work)
    print(f"{len(run)} jobs, {checks} checks in the passing jobs, {failed} failed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
