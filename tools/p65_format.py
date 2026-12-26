"""P65 version 2 image construction and validation.

Version 2 bank numbers are logical: the loader places the banks anywhere in
EXRAM. See docs/p65/P65_FILE_FORMAT.md.
"""

from dataclasses import dataclass
import struct
import zlib

MAGIC = b"P65C"
FORMAT_VERSION = 2
KERNEL_ABI_VERSION = 2
HEADER_SIZE = 64
BANK_SIZE = 0x4000
BANK_COUNT_MAX = 32
IMAGE_SIZE_MAX = BANK_SIZE * BANK_COUNT_MAX
FLAGS_MASK = 0
HARDWARE_MASK = 0x3F
MODULE_APP = 1  # reserved: 2 DRIVER, 3 LIBRARY, 4 BASIC_EXT, 5 SERVICE
MODULE_INTERFACE_VERSION = 1
# Header $38-$3F: type, interface version, init, shutdown, extension table.
# Only plain applications exist so far, so the addresses must be zero.
MODULE_FIELDS = bytes((MODULE_APP, MODULE_INTERFACE_VERSION)) + bytes(6)


@dataclass(frozen=True)
class P65Header:
    flags: int
    bank_count: int
    image_size: int
    entry_bank: int
    entry_address: int
    minimum_abi: int
    image_crc32: int
    required_hardware: int
    name: str


def _crc32_image(image):
    checksum_image = bytearray(image)
    checksum_image[0x10:0x14] = b"\0\0\0\0"
    return zlib.crc32(checksum_image) & 0xFFFFFFFF


def _decode_header(image):
    if len(image) < HEADER_SIZE:
        raise ValueError("Image is shorter than the 64-byte P65 header.")
    if image[0:4] != MAGIC:
        raise ValueError("Invalid P65 magic.")
    if image[4] == 1:
        raise ValueError("P65 version 1 images are not supported; rebuild them as version 2.")
    if image[4] != FORMAT_VERSION:
        raise ValueError("Unsupported P65 format version.")
    if image[5] != HEADER_SIZE:
        raise ValueError("Invalid P65 header size.")

    flags = image[6]
    bank_count = image[7]
    image_size = struct.unpack_from("<I", image, 8)[0]
    entry_bank = image[0x0C]
    entry_address = struct.unpack_from("<H", image, 0x0D)[0]
    minimum_abi = image[0x0F]
    image_crc32 = struct.unpack_from("<I", image, 0x10)[0]
    required_hardware = struct.unpack_from("<I", image, 0x14)[0]
    name_field = image[0x18:0x38]
    terminator = name_field.find(b"\0")

    if flags & ~FLAGS_MASK:
        raise ValueError("P65 header contains undefined flags.")
    if not 1 <= bank_count <= BANK_COUNT_MAX:
        raise ValueError("P65 bank count must be between 1 and 32.")
    if not HEADER_SIZE < image_size <= IMAGE_SIZE_MAX:
        raise ValueError("P65 image size must be between 65 bytes and 512 KiB.")
    if bank_count != (image_size + BANK_SIZE - 1) // BANK_SIZE:
        raise ValueError("P65 bank count does not match the image size.")
    if entry_address < 0x8000 or entry_address > 0xBFFF:
        raise ValueError("P65 entry address must be in $8000-$BFFF.")
    entry_offset = entry_bank * BANK_SIZE + entry_address - 0x8000
    if entry_bank >= bank_count or entry_offset < HEADER_SIZE or entry_offset >= image_size:
        raise ValueError("P65 entry point is outside the application image.")
    if required_hardware & ~HARDWARE_MASK:
        raise ValueError("P65 header requests undefined hardware.")
    if terminator < 0 or any(name_field[terminator + 1:]):
        raise ValueError("P65 application name must be NUL-terminated and zero-padded.")
    try:
        name = name_field[:terminator].decode("ascii")
    except UnicodeDecodeError as error:
        raise ValueError("P65 application name is not printable ASCII.") from error
    if any(not 32 <= ord(ch) < 127 for ch in name):
        raise ValueError("P65 application name is not printable ASCII.")
    if image[0x38:HEADER_SIZE] != MODULE_FIELDS:
        raise ValueError("Unsupported P65 module type, interface or reserved fields.")

    return P65Header(flags, bank_count, image_size, entry_bank, entry_address,
                     minimum_abi, image_crc32, required_hardware, name)


def parse_image(image):
    """Validate a complete P65 image and return its decoded header."""
    image = bytes(image)
    header = _decode_header(image)
    if len(image) != header.image_size:
        raise ValueError("P65 file length does not match the declared image size.")
    if _crc32_image(image) != header.image_crc32:
        raise ValueError("P65 image CRC32 mismatch.")
    return header


def build_image(banks, name, entry_bank, entry_address,
                minimum_abi=KERNEL_ABI_VERSION, required_hardware=0, flags=0):
    """Build a P65 v2 image from ordered bank files with 64 bytes reserved in bank 0."""
    banks = [bytes(bank) for bank in banks]
    if not banks or len(banks) > BANK_COUNT_MAX:
        raise ValueError("Provide between 1 and 32 bank files.")
    if len(banks[0]) < HEADER_SIZE:
        raise ValueError("Bank 0 must reserve the first 64 bytes for the P65 header.")
    if any(not bank or len(bank) > BANK_SIZE for bank in banks):
        raise ValueError("Each bank file must contain between 1 byte and 16 KiB.")
    if any(len(bank) != BANK_SIZE for bank in banks[:-1]):
        raise ValueError("Every bank except the last must contain exactly 16 KiB.")
    if flags & ~FLAGS_MASK:
        raise ValueError("P65 v2 does not define any flags.")
    if not 0 <= required_hardware <= 0xFFFFFFFF or required_hardware & ~HARDWARE_MASK:
        raise ValueError("Required hardware contains undefined bits.")
    if not 0 <= minimum_abi <= 0xFF:
        raise ValueError("Minimum ABI version must fit in one byte.")
    if not 0 <= entry_bank < BANK_COUNT_MAX:
        raise ValueError("Entry bank must be between 0 and 31.")
    if not 0x8000 <= entry_address <= 0xBFFF:
        raise ValueError("Entry address must be in $8000-$BFFF.")

    image = bytearray(b"".join(banks))
    bank_count = (len(image) + BANK_SIZE - 1) // BANK_SIZE
    image[0:HEADER_SIZE] = bytes(HEADER_SIZE)
    image[0:4] = MAGIC
    image[4] = FORMAT_VERSION
    image[5] = HEADER_SIZE
    image[6] = flags
    image[7] = bank_count
    struct.pack_into("<I", image, 8, len(image))
    image[0x0C] = entry_bank
    struct.pack_into("<H", image, 0x0D, entry_address)
    image[0x0F] = minimum_abi
    image[0x10:0x14] = bytes(4)
    struct.pack_into("<I", image, 0x14, required_hardware)

    try:
        encoded_name = name.encode("ascii")
    except (AttributeError, UnicodeEncodeError) as error:
        raise ValueError("Application name must be printable ASCII.") from error
    if any(not 32 <= byte < 127 for byte in encoded_name) or len(encoded_name) > 31:
        raise ValueError("Application name must fit in 31 printable ASCII bytes.")
    image[0x18:0x38] = encoded_name.ljust(32, b"\0")
    image[0x38:HEADER_SIZE] = MODULE_FIELDS

    checksum = _crc32_image(image)
    struct.pack_into("<I", image, 0x10, checksum)
    result = bytes(image)
    parse_image(result)
    return result
