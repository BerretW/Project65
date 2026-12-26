import subprocess
import sys
import tempfile
import unittest
import zlib
from pathlib import Path

from p65_format import BANK_SIZE, HEADER_SIZE, IMAGE_SIZE_MAX, build_image, parse_image


def one_bank():
    return build_image([bytes(HEADER_SIZE) + b"\xEA"], "HELLO", 0, 0x8040,
                       minimum_abi=1, required_hardware=1)


class P65FormatTests(unittest.TestCase):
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
                              (0x14, 0x40), (0x38, 2), (0x39, 2), (0x3A, 1),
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
