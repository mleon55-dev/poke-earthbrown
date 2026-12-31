#!/usr/bin/env python3
"""tests/scratch.py against a small ELF built here. No ROM, toolchain or emulator.

    python -B tests/test_scratch.py
"""

import contextlib
import io
import re
import struct
import sys
import tempfile
import unittest
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import scratch  # noqa: E402

LINKED_END = 0x0203FC08  # where EarthBrown's linked EWRAM ended when the old mailbox overlapped it
GMAIN = 0x030030F0


def build(folder, ewram_size=LINKED_END - 0x02000000):
    """test.elf and test.gba: code in ROM, a NOLOAD EWRAM section and a gMain symbol."""
    code = bytes(range(256)) * 2
    names = b"\0.text\0ewram\0.symtab\0.strtab\0.shstrtab\0"
    strings = b"\0gMain\0"
    symbols = bytes(16) + struct.pack("<IIIBBH", 1, GMAIN, 0x20, 0x11, 0, 0xFFF1)
    header, segment = 52, 32
    offset = header + segment
    blobs, at = [], []
    for blob in (code, symbols, strings, names):
        at.append(offset)
        blobs.append(blob)
        offset += len(blob)

    def section(name, kind, flags, address, start, size, link=0, entry=0):
        return struct.pack("<10I", names.index(name), kind, flags, address, start, size, link, 0, 1, entry)

    sections = [bytes(40),
                section(b".text\0", 1, 6, scratch.ROM_START, at[0], len(code)),
                section(b"ewram\0", 8, 3, 0x02000000, at[0], ewram_size),
                section(b".symtab\0", 2, 0, 0, at[1], len(symbols), link=4, entry=16),
                section(b".strtab\0", 3, 0, 0, at[2], len(strings)),
                section(b".shstrtab\0", 3, 0, 0, at[3], len(names))]
    ident = b"\x7fELF\x01\x01\x01" + bytes(9)
    data = ident + struct.pack("<HHIIIIIHHHHHH", 2, 40, 1, scratch.ROM_START, header, offset, 0,
                               header, segment, 1, 40, len(sections), 5)
    data += struct.pack("<8I", 1, at[0], scratch.ROM_START, scratch.ROM_START, len(code), len(code), 5, 4)
    data += b"".join(blobs) + b"".join(sections)
    rom = Path(folder) / "test"
    rom.with_suffix(".elf").write_bytes(data)
    rom.with_suffix(".gba").write_bytes(code)
    return rom


def stub(mailbox, main=GMAIN):
    return struct.pack("<II", mailbox, main).ljust(68, b"\0")


def script(mailbox, code=0x0203FD00):
    return f"-- old mailbox was 0x0203FC00\nlocal MAILBOX, STUB = {mailbox:#010x}, {code:#010x} -- scratch\n"


class PreflightTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.rom = build(folder.name)

    def passes(self, *args, **kwargs):
        with contextlib.redirect_stdout(io.StringIO()) as out:
            scratch.preflight("suite", [self.rom], *args, **kwargs)
        return out.getvalue()

    def fails(self, *args, **kwargs):
        with self.assertRaises(SystemExit) as caught:
            scratch.preflight("suite", [self.rom], *args, **kwargs)
        return str(caught.exception.code)

    def test_known_bad_range_names_suite_elf_and_conflict(self):
        message = self.fails(script(0x0203FC00), stub(0x0203FC00))
        self.assertIn("suite: ", message)
        self.assertIn(f"{self.rom}.elf", message)
        self.assertIn("MAILBOX 0x0203fc00-0x0203fc2f overlaps linked section ewram 0x02000000-0x0203fc07", message)

    def test_valid_replacement_passes(self):
        out = self.passes(script(0x0203FD80), stub(0x0203FD80))
        self.assertIn("MAILBOX 0x0203fd80-0x0203fdaf", out)
        self.assertIn("linked EWRAM ends 0x0203fc07", out)

    def test_adjacent_ranges_are_accepted(self):
        # The mailbox starts where linked data ends, the stub where the mailbox
        # ends, a buffer where the stub ends, and the last one ends at EWRAM's.
        after_stub = LINKED_END + 0x30 + 68
        self.passes(script(LINKED_END, LINKED_END + 0x30), stub(LINKED_END),
                    extra=[("BUFFER", after_stub, 4), ("LAST", scratch.EWRAM_END - 4, 4)])

    def test_one_byte_into_linked_data_fails(self):
        self.assertIn("overlaps linked section", self.fails(script(LINKED_END - 1), stub(LINKED_END - 1)))

    def test_buffers_that_collide_fail(self):
        message = self.fails(script(0x0203FD10), stub(0x0203FD10))
        self.assertIn("MAILBOX 0x0203fd10-0x0203fd3f collides with STUB 0x0203fd00-0x0203fd43", message)

    def test_range_past_ewram_fails(self):
        message = self.fails(script(0x0203FD80), stub(0x0203FD80), extra=[("BIG", 0x0203FFF0, 0x20)])
        self.assertIn("BIG at 0x0203fff0, 0x20 bytes, is not inside EWRAM", message)

    def test_stub_must_match_the_script_and_the_rom(self):
        self.assertIn("does not use the mailbox", self.fails(script(0x0203FD80), stub(0x0203FF00)))
        self.assertIn("gMain", self.fails(script(0x0203FD80), stub(0x0203FD80, GMAIN + 4)))

    def test_rom_must_match_the_elf(self):
        rom = self.rom.with_suffix(".gba")
        data = bytearray(rom.read_bytes())
        data[scratch.HEADER_SIZE - 1] ^= 1  # the header is gbafix's to change
        rom.write_bytes(data)
        self.passes(script(0x0203FD80), stub(0x0203FD80))
        data[scratch.HEADER_SIZE] ^= 1
        rom.write_bytes(data)
        self.assertIn("does not match the .elf", self.fails(script(0x0203FD80), stub(0x0203FD80)))

    def test_every_address_must_be_declared_and_sized(self):
        base, code = script(0x0203FD80), stub(0x0203FD80)
        self.assertIn("outside a `local NAME", self.fails(base + "emu:write8(0x0203FE00, 0)\n", code))
        self.assertIn("sizes were given", self.fails(base + "local SCRATCH = 0x0203FE00\n", code))
        self.assertIn("sizes were given", self.fails(base, code, sizes={"SCRATCH": 4}))

    def test_computed_declaration_that_the_old_parser_accepted(self):
        # On its own, so that nothing else sits at the address the old parser read.
        line = "local SCRATCH = 0x0203FD80 - 0x180"
        sizes = {"SCRATCH": 4}
        old = re.match(r"^local ([A-Za-z_]\w*(?:, *[A-Za-z_]\w*)*) *= *"
                       r"(0x[0-9A-Fa-f]+(?:, *0x[0-9A-Fa-f]+)*)", line)
        linked = scratch.linked_ewram(f"{self.rom}.elf")
        # The old parser read the leading literal only, which is clear of linked
        # data. Lua computes an address inside it.
        self.assertEqual(int(old[2], 16), 0x0203FD80)
        self.assertEqual(scratch.conflicts([("SCRATCH", 0x0203FD80, 4)], linked), [])
        self.assertTrue(scratch.conflicts([("SCRATCH", 0x0203FD80 - 0x180, 4)], linked))
        message = self.fails(line + "\n", sizes=sizes)
        self.assertIn(f"line 1, `{line}`", message)
        self.assertIn("one standalone hex literal for each", message)

    def test_other_computed_declarations_fail(self):
        code, sizes = stub(0x0203FD80), {"SCRATCH": 4}
        for declaration in ("local SCRATCH = (0x0203FE00)",
                            "local SCRATCH = 0x0203FE00 + OFFSET",
                            "local SCRATCH = BASE + 0x200",
                            "local SCRATCH = 33816064",
                            "local SCRATCH, OTHER = 0x0203FE00",
                            "local SCRATCH = 0x0203FE00, 0x0203FE10",
                            "local SCRATCH = 0x0203FE00 --[[ note ]] - 0x200",
                            "local SCRATCH = 0x0203FE00\n    - 0x200",
                            "local SCRATCH = 0x0203FE00 -- note\n\n    or nil",
                            "local SCRATCH =\n    0x0203FE00"):
            with self.subTest(declaration):
                message = self.fails(script(0x0203FD80) + declaration + "\n", code, sizes=sizes)
                self.assertIn("standalone hex literal", message)
                self.assertIn("line 3, `local SCRATCH", message)

    def test_alternate_spellings_are_checked_by_value(self):
        code = stub(0x0203FD80)
        for spelling in ("0X0203FC00", "0x000203FC00", "0x203fc00"):
            with self.subTest(spelling):
                message = self.fails(script(0x0203FD80) + f"local SCRATCH = {spelling}\n", code,
                                     sizes={"SCRATCH": 4})
                self.assertIn("SCRATCH 0x0203fc00-0x0203fc03 overlaps linked section", message)

    def test_undeclared_addresses_fail_in_any_spelling(self):
        base, code = script(0x0203FD80), stub(0x0203FD80)
        for spelling in ("0X0203FC00", "0x000000000203FC00", "0x203FC00", "33815552", "033815552",
                         "33815552.0", "3.3815552e7", "0x203FCp8", '"0x0203FC00"'):
            with self.subTest(spelling):
                message = self.fails(base + f"emu:write8({spelling}, 0)\n", code)
                self.assertIn("outside a `local NAME", message)

    def test_grouped_declaration_with_a_trailing_comment_passes(self):
        out = self.passes("  local MAILBOX,STUB , SCRATCH =  0X0203FD80, 0x000203FD00,0x0203fe00  -- was 0x0203FC00 - 4\n"
                          "--[[ an old block:\nlocal SCRATCH = 0x0203FC00 - 4\n]]\n"
                          'local NOTE = "-- not a comment" .. 33\n', stub(0x0203FD80), {"SCRATCH": 4})
        self.assertIn("SCRATCH 0x0203fe00-0x0203fe03", out)

    def test_declaration_in_a_string_declares_nothing(self):
        text = "local SCRATCH = 0x0203FD80"
        for string in (f"[[\n{text}\n]]", f"[=[\n{text}\n]=]", f"[==[{text}]==]", f'"{text}"', f"'{text}'",
                       f'"\\z\n  {text}"'):
            with self.subTest(string):
                message = self.fails(f"local NOTE = {string}\n", sizes={"SCRATCH": 4})
                self.assertIn("scratch EWRAM check failed", message)
                if "\\z" not in string:
                    self.assertIn("the script declares [], but sizes were given for ['SCRATCH']", message)

    def test_a_string_repeating_a_declaration_does_not_conflict(self):
        real = "local SCRATCH = 0x0203FE00\n"
        for string in ("[[\nlocal SCRATCH = 0x0203FD80\n]]", "[=[\n  local SCRATCH = 0x0203FC00\n]] ]=]",
                       "[[local SCRATCH = 0x0203FD80]]", '"local SCRATCH = 0x0203FD80"',
                       '"local SCRATCH = 4"', "[[\nlocal SCRATCH = BASE - 4\n]]"):
            with self.subTest(string):
                out = self.passes(real + f"local NOTE = {string}\n", sizes={"SCRATCH": 4})
                self.assertIn("SCRATCH 0x0203fe00-0x0203fe03;", out)

    def test_other_strings_holding_an_address_still_fail(self):
        real = "local SCRATCH = 0x0203FE00\n"
        for string in ("[[\nlocal OTHER = 0x0203FD80\n]]", "[=[see local SCRATCH = 0x0203FD80]=]",
                       '"write at 0x0203FC00"', "[[0x0203FC00]]"):
            with self.subTest(string):
                message = self.fails(real + f"emu:write8({string}, 0)\n", sizes={"SCRATCH": 4})
                self.assertIn("outside a `local NAME", message)

    def test_line_numbers_count_the_lines_of_strings_and_comments(self):
        source = ("local NOTE = [=[\none\ntwo\n]=]\n--[[\nthree\n]]\n"
                  "local SCRATCH = 0x0203FD80 - 0x180\n")
        self.assertIn("line 8, `local SCRATCH = 0x0203FD80 - 0x180`",
                      self.fails(source, sizes={"SCRATCH": 4}))


if __name__ == "__main__":
    unittest.main()
