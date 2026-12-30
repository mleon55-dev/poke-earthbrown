#!/usr/bin/env python3
"""run.run's handling of mGBA's qt.ini, with Popen mocked. Starts no emulator."""
import importlib.util
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
# Loaded under another name: run.py itself imports tests/roamer/run.py as "run".
spec = importlib.util.spec_from_file_location("movedetails_run", HERE / "run.py")
md = importlib.util.module_from_spec(spec)
spec.loader.exec_module(md)

# Bytes that a text-mode round trip would not keep: CRLF, bare LF, NUL, non-UTF-8.
ORIGINAL = b"[General]\r\nname=\xff\x00\n"


class SettingsTest(unittest.TestCase):
    def check(self, existing, launch=None, kill=None, wait=None):
        """One run; an argument other than existing is the error that call raises."""
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            settings = root / "qt.ini"
            if existing:
                settings.write_bytes(ORIGINAL)
            rom = root / "test.gba"
            rom.write_bytes(b"not a ROM")
            process = mock.Mock()
            process.poll.return_value = None  # still running at cleanup
            process.kill.side_effect = kill
            process.wait.side_effect = wait

            def popen(command):
                # The autorun entry is in place while the process starts.
                self.assertIn(b"[autorunSettings]", settings.read_bytes())
                if launch:
                    raise launch
                return process

            args = SimpleNamespace(mgba=str(root / "mGBA.exe"), timeout=0)
            error = launch or kill or wait
            with mock.patch.object(md.subprocess, "Popen", side_effect=popen) as opened:
                if error:
                    with self.assertRaises(type(error)) as caught:
                        md.run(args, root / "work", "eb-fixed", rom, b"", {})
                    self.assertIs(caught.exception, error)
                else:
                    md.run(args, root / "work", "eb-fixed", rom, b"", {})
            opened.assert_called_once()
            self.assertEqual(process.kill.call_count, 0 if launch else 1)
            self.assertEqual(process.wait.call_count, 0 if launch or kill else 1)
            if existing:
                self.assertEqual(settings.read_bytes(), ORIGINAL)
            else:
                self.assertFalse(settings.exists())

    def both(self, **errors):
        for existing in (True, False):
            with self.subTest(existing=existing):
                self.check(existing, **errors)

    def test_success(self):
        self.both()

    def test_launch_failure(self):
        self.both(launch=FileNotFoundError("launch"))

    def test_kill_failure(self):
        self.both(kill=PermissionError("kill"))

    def test_wait_failure(self):
        self.both(wait=OSError("wait"))


if __name__ == "__main__":
    unittest.main()
