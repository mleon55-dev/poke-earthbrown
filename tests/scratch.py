"""Preflight for the fixed EWRAM addresses a test writes inside the emulator.

A test names its scratch addresses in its Lua script, one declaration per line:

    local MAILBOX, STUB, PARTY = 0x0203FD80, 0x0203FD00, 0x0203FE00

and its runner gives preflight() the size of each buffer. preflight() reads the
addresses from the script and each ROM's matching .elf, and stops the run before
mGBA starts if a range reaches linked EWRAM (NOLOAD sections included), collides
with another of the test's ranges or leaves EWRAM.

Each name gets one hex literal and nothing else: a computed value is rejected,
and so is an EWRAM address written any other way or anywhere else. Text inside a
string declares nothing. An EWRAM address in a string still counts as a use of
it, unless the line it is on only repeats a declaration of sized buffers.
Arithmetic on a declared name later in the script is not followed, nor is code
run from a string; the sizes must cover what they write.

Standard library only; the ELF is read directly, so no tool has to be found.
"""

import re
import struct
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]

EWRAM_START, EWRAM_END = 0x02000000, 0x02040000
ROM_START, ROM_END = 0x08000000, 0x0A000000
# gbafix rewrites the cartridge header of the .gba, so it may differ from the .elf.
HEADER_SIZE = 0xC0
MAILBOX_SIZE = 0x30  # the stubs' function, arguments, callback, result and done flag

NAME = r"[A-Za-z_]\w*"
HEX = r"0[xX][0-9A-Fa-f]+"
# A whole line that may declare scratch addresses, once comments and strings are removed.
DECLARATION = re.compile(rf"[ \t]*local[ \t]+({NAME}(?:[ \t]*,[ \t]*{NAME})*)[ \t]*="
                         rf"[ \t]*({HEX}(?:[ \t]*,[ \t]*{HEX})*)[ \t\r]*")
# The start of any local assignment, to find the ones that have to be a DECLARATION.
ASSIGNMENT = re.compile(rf"\blocal[ \t]+({NAME}(?:\s*,\s*{NAME})*)\s*=")
# What would make Lua read on into the next line as part of the same value.
CONTINUATION = re.compile(r"\s*(?:[-+*/%^&|~<>=,]|\.\.|(?:and|or)\b)")
# Lua comments, and the strings that may hold what only looks like one.
COMMENT_OR_STRING = re.compile(r"""(?P<comment>--\[(?P<c>=*)\[.*?(?:\](?P=c)\]|\Z)|--[^\n]*)"""
                               r"""|(?P<open>\[(?P<s>=*)\[).*?(?:\](?P=s)\]|\Z)"""
                               r"""|"(?:\\z\s*|\\.|[^"\\\n])*"|'(?:\\z\s*|\\.|[^'\\\n])*'""", re.S)
# Every numeral Lua accepts. Names are matched too, so their digits are not numbers.
NUMERAL = re.compile(r"\.\.|[A-Za-z_]\w*|(?P<number>"
                     r"0[xX](?:[0-9A-Fa-f]+(?:\.[0-9A-Fa-f]*)?|\.[0-9A-Fa-f]+)(?:[pP][+-]?\d+)?"
                     r"|(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?)")

SHF_ALLOC, SHT_SYMTAB, PT_LOAD = 2, 2, 1


def span(start, size):
    return f"{start:#010x}-{start + size - 1:#010x}"


def overlap(start, size, other, other_size):
    return start < other + other_size and other < start + size


def read_elf(path):
    """A little-endian ELF32 as (its bytes, section headers, program headers)."""
    data = Path(path).read_bytes()
    if data[:6] != b"\x7fELF\x01\x01":
        raise ValueError(f"{path} is not a little-endian ELF32 file")
    phoff, shoff = struct.unpack_from("<II", data, 0x1C)
    phentsize, phnum, shentsize, shnum, shstrndx = struct.unpack_from("<HHHHH", data, 0x2A)
    sections = [struct.unpack_from("<10I", data, shoff + i * shentsize) for i in range(shnum)]
    segments = [struct.unpack_from("<8I", data, phoff + i * phentsize) for i in range(phnum)]
    names = sections[shstrndx][4]
    sections = [(data[names + s[0]:data.index(0, names + s[0])].decode(), *s[1:]) for s in sections]
    return data, sections, segments


def linked_ewram(elf):
    """[(section, start, size)] of every allocated section in EWRAM."""
    _, sections, _ = read_elf(elf)
    return [(name, address, size) for name, _, flags, address, _, size, *_ in sections
            if flags & SHF_ALLOC and size and overlap(address, size, EWRAM_START, EWRAM_END - EWRAM_START)]


def elf_symbol(elf, wanted):
    data, sections, _ = read_elf(elf)
    for _, kind, _, _, offset, size, link, _, _, entry in sections:
        if kind != SHT_SYMTAB:
            continue
        strings = sections[link][4]
        for at in range(offset, offset + size, entry):
            name, value = struct.unpack_from("<II", data, at)
            if data[strings + name:data.index(0, strings + name)].decode() == wanted:
                return value
    return None


def rom_matches(elf, gba):
    """Whether every part of the .elf that is loaded into the ROM is in the .gba."""
    data, _, segments = read_elf(elf)
    rom = Path(gba).read_bytes()
    loaded = False
    for kind, offset, _, address, size, *_ in segments:
        if kind != PT_LOAD or not size or not ROM_START <= address < ROM_END:
            continue
        skip = max(0, ROM_START + HEADER_SIZE - address)
        at = address - ROM_START
        if rom[at + skip:at + size] != data[offset + skip:offset + size]:
            return False
        loaded = True
    return loaded


def strip_comments(script):
    """The script without its comments, on the same line numbers."""
    return COMMENT_OR_STRING.sub(
        lambda m: " " + "\n" * m[0].count("\n") if m["comment"] else m[0], script)


def mask_strings(code):
    """code with every character of its strings, newlines apart, made a `"`.

    Positions and line numbers stay the same, and no name or number is left in a
    string. code has no comments left.
    """
    return COMMENT_OR_STRING.sub(lambda m: re.sub(r"[^\n]", '"', m[0]), code)


def quoted_declarations(code, sizes):
    """The spans, in strings, of lines that only repeat a declaration of sized buffers."""
    spans = []
    for string in COMMENT_OR_STRING.finditer(code):
        opening = len(string["open"] or '"')
        at = string.start() + opening
        for line in code[at:string.end() - opening].split("\n"):
            match = DECLARATION.fullmatch(line)
            if match:
                names = [name.strip() for name in match[1].split(",")]
                if len(names) == len(match[2].split(",")) and set(names) <= set(sizes):
                    spans.append(range(at, at + len(line)))
            at += len(line) + 1
    return spans


def number(text):
    """The value of a Lua numeral."""
    if text[:2].lower() != "0x":
        return float(text)
    return float.fromhex(text) if any(c in text for c in ".pP") else int(text, 16)


def ewram_numerals(code):
    """[(position, text)] of every numeral, however spelled, that is an EWRAM address."""
    return [(m.start(), m["number"]) for m in NUMERAL.finditer(code)
            if m["number"] and EWRAM_START <= number(m["number"]) < EWRAM_END]


def declared(script, sizes):
    """[(name, start, size)] of the scratch addresses a Lua script declares."""
    code = strip_comments(script)
    bare = mask_strings(code)  # where declarations are looked for
    quoted = quoted_declarations(code, sizes)
    addresses = [(at, text) for at, text in ewram_numerals(code)
                 if not any(at in span_ for span_ in quoted)]
    found, accepted = {}, []
    for assignment in ASSIGNMENT.finditer(bare):
        start = code.rfind("\n", 0, assignment.start()) + 1
        end = code.find("\n", assignment.end())
        end = len(code) if end < 0 else end
        names = [name.strip() for name in assignment[1].split(",")]
        # Only a line that names a sized buffer or holds an EWRAM address matters.
        if not (set(names) & set(sizes) or any(assignment.end() <= at < end for at, _ in addresses)):
            continue
        where = f"line {code.count(chr(10), 0, start) + 1}, `{code[start:end].strip()}`"
        match = DECLARATION.fullmatch(bare[start:end])
        values = match[2].split(",") if match else []
        if len(values) != len(names):
            raise ValueError(f"{where}: a scratch declaration must be `local` names "
                             "with one standalone hex literal for each")
        if CONTINUATION.match(bare, end):
            raise ValueError(f"{where}: the value continues on the next line, "
                             "so it is not a standalone hex literal")
        accepted.append(range(start, end))
        for name, value in zip(names, values):
            address = int(value.strip(), 16)
            if not EWRAM_START <= address < EWRAM_END:
                continue
            if found.setdefault(name, address) != address:
                raise ValueError(f"{name} is declared at two addresses")
    for at, text in addresses:
        if not any(at in span_ for span_ in accepted):
            raise ValueError(f"line {code.count(chr(10), 0, at) + 1} uses the EWRAM address {text} "
                             "outside a `local NAME = 0x...` declaration")
    if set(found) != set(sizes):
        raise ValueError(f"the script declares {sorted(found)}, but sizes were given for {sorted(sizes)}")
    return [(name, address, sizes[name]) for name, address in found.items()]


def conflicts(ranges, linked):
    """What is wrong with [(name, start, size)] ranges. Adjacent ranges are fine."""
    problems = []
    for index, (name, start, size) in enumerate(ranges):
        if size <= 0 or start < EWRAM_START or start + size > EWRAM_END:
            problems.append(f"{name} at {start:#010x}, {size:#x} bytes, is not inside EWRAM")
            continue
        for section, at, length in linked:
            if overlap(start, size, at, length):
                problems.append(f"{name} {span(start, size)} overlaps linked section "
                                f"{section} {span(at, length)}")
        for other, at, length in ranges[index + 1:]:
            if overlap(start, size, at, length):
                problems.append(f"{name} {span(start, size)} collides with {other} {span(at, length)}")
    return problems


def preflight(suite, roms, script, stub=None, sizes=None, extra=()):
    """Stop unless the test's scratch EWRAM is free in every one of its ROMs.

    roms are paths with or without their extension, relative to the repository,
    each with a .gba and a matching .elf. script is the Lua source mGBA will run.
    stub is the assembled call stub the script loads at STUB, through the mailbox
    at MAILBOX. sizes gives every other declared buffer, in bytes. extra lists
    (name, start, size) ranges the script does not declare.
    """
    sizes = dict(sizes or {})
    if stub is not None:
        stub = bytes(stub)
        sizes.update(MAILBOX=MAILBOX_SIZE, STUB=len(stub))
    try:
        ranges = declared(script, sizes) + list(extra)
    except ValueError as error:
        sys.exit(f"{suite}: scratch EWRAM check failed: {error}")
    addresses = {name: start for name, start, _ in ranges}
    for rom in roms:
        base = REPO / rom
        if base.suffix in (".gba", ".elf"):
            base = base.with_suffix("")
        elf, gba = Path(f"{base}.elf"), Path(f"{base}.gba")
        problems = []
        try:
            linked = linked_ewram(elf)
            if not rom_matches(elf, gba):
                problems.append(f"{gba.name} does not match the .elf")
            if stub is not None:
                if addresses["MAILBOX"].to_bytes(4, "little") not in stub:
                    problems.append(f"the stub does not use the mailbox at {addresses['MAILBOX']:#010x}")
                main = elf_symbol(elf, "gMain")
                if main is None or main.to_bytes(4, "little") not in stub:
                    problems.append("the stub does not use this ROM's gMain")
        except (OSError, ValueError) as error:
            sys.exit(f"{suite}: scratch EWRAM check failed: {error}")
        problems += conflicts(ranges, linked)
        if problems:
            sys.exit(f"{suite}: {elf}: scratch EWRAM check failed: " + "; ".join(problems))
        end = max(start + size for _, start, size in linked)
        print(f"scratch: {suite}: {gba}: " + ", ".join(f"{name} {span(start, size)}" for name, start, size in ranges)
              + f"; linked EWRAM ends {end - 1:#010x}", flush=True)
