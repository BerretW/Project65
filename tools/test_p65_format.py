import subprocess
import sys
import tempfile
import unittest
import zlib
from pathlib import Path

from p65_format import BANK_SIZE, HEADER_SIZE, IMAGE_SIZE_MAX, build_image, parse_image
from build_identity import BuildIdentity, FOOTER_SIZE, stamp_image, image_identity


def one_bank():
    return build_image([bytes(HEADER_SIZE) + b"\xEA"], "HELLO", 0, 0x8040,
                       minimum_abi=1, required_hardware=1)


class P65FormatTests(unittest.TestCase):
    def test_optional_build_identity(self):
        identity = BuildIdentity("A" * 40, False)
        original = one_bank()
        stamped = stamp_image(original, identity)
        self.assertEqual(len(stamped), len(original) + FOOTER_SIZE)
        self.assertEqual(parse_image(stamped).bank_count, parse_image(original).bank_count)
        self.assertEqual(image_identity(stamped), identity)
        self.assertIsNone(image_identity(original))
        self.assertNotEqual(parse_image(stamped).image_crc32, parse_image(original).image_crc32)
        dirty = stamp_image(original, BuildIdentity("A" * 40, True))
        self.assertTrue(image_identity(dirty).dirty)
        self.assertNotEqual(parse_image(dirty).image_crc32, parse_image(stamped).image_crc32)
        self.assertEqual(stamp_image(original, BuildIdentity()), original)
        full = build_image([bytes(BANK_SIZE)], "FULL", 0, 0x8040)
        self.assertEqual(stamp_image(full, identity), full)
        multi = build_image([bytes(BANK_SIZE), b"X"], "MULTI", 0, 0x8040)
        multi_stamped = stamp_image(multi, identity)
        self.assertEqual(parse_image(multi_stamped).bank_count, 2)
        self.assertEqual(image_identity(multi_stamped), identity)
        with self.assertRaisesRegex(ValueError, "CRC32"):
            image_identity(stamped[:-1] + b"X")

    def test_round_trip_and_crc32_iso_hdlc(self):
        image = one_bank()
        header = parse_image(image)
        self.assertEqual(zlib.crc32(b"123456789") & 0xFFFFFFFF, 0xCBF43926)
        self.assertEqual((header.name, header.image_size, header.bank_count),
                         ("HELLO", 65, 1))
        self.assertEqual((header.entry_bank, header.entry_address), (0, 0x8040))
        self.assertEqual(header.required_hardware, 1)
        self.assertEqual(header.image_crc32, int.from_bytes(image[0x10:0x14], "little"))

    def test_all_banks_and_exact_capacity(self):
        banks = [bytearray(BANK_SIZE) for _ in range(32)]
        for bank in banks:
            bank[0] = 0xEA
        image = build_image(banks, "FULL512", 0, 0x8040)
        header = parse_image(image)
        self.assertEqual(len(image), IMAGE_SIZE_MAX)
        self.assertEqual(header.bank_count, 32)

    def test_header_and_payload_corruption_rejected(self):
        image = one_bank()
        for offset, value in ((0, ord("X")), (4, 3), (5, 63), (6, 1),
                              (7, 2), (0x0C, 1), (0x0D, 0x00),
                              (0x14, 0x40), (0x38, 4), (0x39, 2), (0x3A, 1),
                              (0x3F, 1)):
            damaged = bytearray(image)
            damaged[offset] = value
            with self.subTest(offset=offset):
                with self.assertRaises(ValueError):
                    parse_image(damaged)

        damaged = bytearray(image)
        damaged[-1] ^= 0x01
        with self.assertRaisesRegex(ValueError, "CRC32"):
            parse_image(damaged)

    def test_version_2_module_fields_and_legacy_rejection(self):
        image = one_bank()
        self.assertEqual(image[4], 2)
        self.assertEqual(image[0x38:0x40], bytes((1, 1, 0, 0, 0, 0, 0, 0)))
        legacy = bytearray(image)
        legacy[4] = 1
        with self.assertRaisesRegex(ValueError, "version 1"):
            parse_image(legacy)

    def test_module_type_and_extension_table(self):
        def build(table, **kwargs):
            bank = bytes(HEADER_SIZE) + b"\x18\x60" + table  # CLC; RTS, table at $8042
            return build_image([bank], "DRV", 0, 0x8040, module_type=2,
                               init_address=0x8040, extension_address=0x8042, **kwargs)

        table = bytes((1, 2, 1, 0x10, 1, 0, 0x40, 0x80, 0x1F, 2, 0, 0x41, 0x80, 0x40, 1))
        header = parse_image(build(table))
        self.assertEqual((header.module_type, header.init_address, header.minimum_abi),
                         (2, 0x8040, 3))
        self.assertEqual(header.exports, ((0x10, 1, 0, 0x8040), (0x1F, 2, 0, 0x8041)))
        self.assertEqual(header.requires, ((0x40, 1),))
        for damaged in (bytes((2, 0, 0)),                           # table version
                        bytes((1, 9, 0)) + bytes(45),               # too many exports
                        bytes((1, 1, 0, 0x10, 0, 0, 0x40, 0x80)),   # version 0
                        bytes((1, 0, 2, 0x40, 1, 0x40, 1)),         # duplicate ID
                        bytes((1, 1, 0, 0x10, 1, 1, 0x40, 0x80)),   # target outside
                        bytes((1, 1, 0, 0x10, 1, 0, 0x10, 0x80)),   # header as code
                        bytes((1, 1, 0, 0x10, 1))):                 # truncated
            with self.subTest(table=damaged), self.assertRaises(ValueError):
                build(damaged)
        with self.assertRaisesRegex(ValueError, "outside bank 0"):
            build_image([bytes(HEADER_SIZE) + b"x"], "DRV", 0, 0x8040, shutdown_address=0x9000)

    def test_transport_padding_is_not_part_of_image(self):
        with self.assertRaisesRegex(ValueError, "file length"):
            parse_image(one_bank() + b"\xFF")

    def test_packer_flash_export(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            bank = root / "bank00.bin"
            output = root / "hello.p65"
            flash = root / "hello-flash.bin"
            bank.write_bytes(bytes(HEADER_SIZE) + b"\xEA")
            result = subprocess.run(
                [sys.executable, str(Path(__file__).with_name("p65pack.py")),
                 "--name", "HELLO", "--entry-bank", "0", "--entry-address", "0x8040",
                 "--flash-output", str(flash), str(output), str(bank)],
                check=False, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(parse_image(output.read_bytes()).name, "HELLO")
            flash_image = flash.read_bytes()
            self.assertEqual(len(flash_image), IMAGE_SIZE_MAX)
            self.assertEqual(flash_image[:65], output.read_bytes())
            self.assertTrue(all(value == 0xFF for value in flash_image[65:]))

    def test_invalid_bank_layout_and_metadata_rejected(self):
        with self.assertRaisesRegex(ValueError, "exactly 16 KiB"):
            build_image([bytes(HEADER_SIZE), b"x", b"y"], "BAD", 0, 0x8040)
        with self.assertRaisesRegex(ValueError, "entry point"):
            build_image([bytes(HEADER_SIZE) + b"x"], "BAD", 0, 0x8000)
        with self.assertRaisesRegex(ValueError, "31 printable ASCII bytes"):
            build_image([bytes(HEADER_SIZE) + b"x"], "N" * 32, 0, 0x8040)


if __name__ == "__main__":
    unittest.main()
