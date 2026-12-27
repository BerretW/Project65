"""Regression tests for the map-based, single-build ROM budget report."""
from pathlib import Path
import tempfile
import unittest

from rom_report import current_budget


# Occupied bytes can themselves be $FF, so scanning the BIN for runs of $FF
# alone must never inflate the free space. DATA runs in RAM and loads at $C100.
MAP = """Modules list:
-------------
demo.o:
    CODE              Offs=000000  Size=003DF6
Segment list:
-------------
Name                   Start     End    Size  Align
ZEROPAGE              000000  000003  000004  00001
OSZEROPAGE            000040  000053  000014  00001
DATA                  000200  000203  000004  00001
BSS                   000204  000213  000010  00001
ROM_PAD               00C000  00C0FF  000100  00001
CODE                  00C104  00FEF9  003DF6  00001
JMPTBL                00FF00  00FFB0  0000B1  00001
ROMTAIL               00FFB1  00FFF7  000047  00001
VECTORS               00FFFA  00FFFF  000006  00001
Exports list by name:
---------------------
__DATA_LOAD__         00C100 RLA
"""


class BudgetTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.map = Path(self.temp.name) / "test.map"
        self.image = Path(self.temp.name) / "test.bin"
        self.map.write_text(MAP, encoding="utf-8")
        self.data = bytearray([0xFF] * 0x4000)
        self.data[0x100:0x104] = b"DATA"
        self.image.write_bytes(self.data)

    def test_exact_ranges_and_data_load(self):
        result = current_budget(self.map, self.image)
        self.assertEqual(result["regions"], [(0xFEFA, 0xFEFF), (0xFFF8, 0xFFF9)])
        self.assertEqual((result["free"], result["main"], result["tail"]), (8, 6, 2))
        self.assertEqual((result["bss"], result["zp"]), (16, 24))

    def test_unmapped_byte_rejected(self):
        self.data[0x3EFA] = 0
        self.image.write_bytes(self.data)
        with self.assertRaisesRegex(ValueError, "contains data"):
            current_budget(self.map, self.image)

    def test_missing_data_load_rejected(self):
        self.map.write_text(MAP.replace("__DATA_LOAD__", "other"), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "__DATA_LOAD__"):
            current_budget(self.map, self.image)

    def test_wrong_rom_size_rejected(self):
        self.image.write_bytes(b"\xFF")
        with self.assertRaisesRegex(ValueError, "16384"):
            current_budget(self.map, self.image)


if __name__ == "__main__":
    unittest.main()
