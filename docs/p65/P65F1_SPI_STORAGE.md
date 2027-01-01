# P65F1 SPI NOR storage format

The V12 ROM implements this format natively ([V12_KERNEL.md](V12_KERNEL.md)).
The earlier resident prototype (`FLASHFS.P65`) passed acceptance on a physical
V11 W25Q64 / CS0 at 4 MHz and is kept in the
[archive](../../archive/pre_v12/examples/flashfs/); the ROM backend itself is
verified in emulation only.

## Hardware

The VIA SPI bus is the primary storage of Project65: PB0 MOSI, PB1 SCK,
PB2 /CS0, PB3–PB6 /CS1–4, PB7 MISO; PORTA (keyboard), timer 1 and the JP1
joystick are unchanged. W25Q64 uses 3.3 V with level conversion.
`EETEST.P65` is a read-only NOR identification test.

## P65F1 on-media layout (version 1, W25Q64)

8 MiB, 2048 sectors of 4096 bytes, 256-byte programming page. Little-endian.
Sectors 0 and 1 are alternating directory copies. Sectors 2..2047 contain
contiguous file extents. Maximum 64 root files, 12.3 ASCII uppercase names,
one active file/directory handle in this provider. File size is LE24.
Usable raw data capacity: 8,380,416 bytes (8 MiB minus 8 KiB metadata).
Each file reserves only ceil(size/4096) sectors; empty files occupy none.
No subdirectories, wear leveling, defragmentation or concurrent handles
yet. A replacement needs free contiguous space for the new version while
the old version remains allocated. The allocator chooses the largest free
run. Fragmentation can deny a write despite enough aggregate free space.

### Directory sector

| Offset | Bytes | Meaning |
|---:|---:|---|
| 0 | 4 | ASCII P65F |
| 4 | 1 | Version 1 |
| 5 | 2 | Generation LE16 |
| 7 | 2 | CRC16 LE16 |
| 9..255 | 247 | Reserved, erased FF |
| 256..2303 | 2048 | 64 records of 32 bytes |
| 2304..4095 | 1792 | Reserved, erased FF |

CRC16-CCITT polynomial 0x1021 initial 0xFFFF, no final XOR: first feed
generation LE16, then all 2048 directory bytes. A record with first byte 0
is vacant. Header pages are programmed last. On mount select the valid CRC
copy with newest generation modulo 16 bits, then verify allocated extents
are inside the data region and non-overlapping.

Each 32-byte file record:

| Offset | Bytes | Meaning |
|---:|---:|---|
| 0 | 17 | NUL-terminated, zero-padded filename (no slash) |
| 17 | 1 | Reserved zero |
| 18 | 2 | Start sector LE16 |
| 20 | 3 | File bytes LE24 |
| 23 | 9 | Reserved zero |

File data begins at start_sector * 4096; padding after EOF is unspecified.
COW writes erase/program/verify new pages in unused sectors. CLOSE writes
the inactive directory sector (erase, records, header). An aborted write
never publishes its record. RENAME and DELETE change metadata only
and publish the same way. On an interrupted commit the older valid directory
usually remains, but there is no guarantee against physical flash faults or
multiple failures. Both directory sectors receive frequent erase cycles;
production use requires wear management and power-failure tests. The older
metadata copy is intended for recovery from an interrupted new commit, not a
permanent snapshot: subsequent writes can reuse sectors no longer referenced
by the current directory.

No chip erase instruction is sent. The transport verifies ID twice before
initialization, WEL and WIP, full sector erasure and every programmed page.
It refuses unknown JEDEC geometries instead of guessing capacity or addresses.
