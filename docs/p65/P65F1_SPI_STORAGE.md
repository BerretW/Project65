# P65F1 internal SPI NOR storage — V11 acceptance / V12 kernel target

Status: resident driver accepted on physical V11 W25Q64 / CS0 at 4 MHz.
EETEST confirmed EF 40 17 and WEL; FLASHTST passed format, final-sector
program/erase, read/write/seek, abort, replacement, rename, stat and delete.
Native ROM migration is separate and still requires its own tests; see
[NATIVE_SPI_KERNEL.md](NATIVE_SPI_KERNEL.md).

## Hardware and boot direction

The VIA SPI bus is now the primary-storage design for Project65. V11 uses
the attached level-shifter prototype; V12+ should integrate it on the board:
PB0 MOSI, PB1 SCK, PB2 /CS0, PB7 MISO, /CS1..4 reserved; PORTA (keyboard),
timer 1 and JP1 joystick unchanged. W25Q64 uses 3.3 V. Dedicated SPI ownership.

The next kernel revision must replace the PicoVGA SD storage transport as its
default, not merely add a mount. Required migration:

1. First validate W25Q64 sector erase/page program and P65F1 file operations
   with the V11 acceptance suite. Do not rely on it for the only copy of data.
2. Implement a small ROM-resident P65F1 reader using the same fixed on-media
   format and bounded SPI transport. Read and checksum the directory in
   chunks; no EXRAM or PicoVGA is necessary to identify/mount the volume.
3. Route native file open/read/close and the default unqualified boot path to
   the FLASH volume. Load SHELL.P65 and AUTOEXEC.BAT directly from /CS0 when
   EXRAM is available; keep recovery monitor and serial upload independent of
   external storage. Bootable content must be provisioned before changing ROM.
4. Implement native write/rename/delete/format with the same COW format while
   preserving the public VFS ABI and adapting legacy SD-specific commands.
   Keep SD as optional external storage rather than a boot dependency.
5. Test reset with PicoVGA absent, blank/corrupt flash, interrupted metadata
   update, no EXRAM, multiple hardware clocks and serial recovery.

The current resident driver does **not** make FLASH the reset-time default;
it must first be loaded by serial or another existing medium. This document
is the migration contract, not a claim that the ROM was already changed.

## P65 programs

- FLASHFS.P65: resident VFS provider (interface $62 v1, mount FLASH:),
  with control interface $63 v1 (X=0 quick format, X=1 final-sector diagnostic;
  A=$A5/Y=$5A).
- FLASHFMT.P65: standalone quick-format utility, asks for Y confirmation.
- FLASHTST.P65: format (optional), create/write/read/seek/EOF, existing-name
  rejection, aborted replacement, shorter replacement, rename, stat and
  delete acceptance.
- EETEST.P65: existing read-only NOR identification test.

Use an EXRAM AppartusOS ROM with the VFSP provider capability. Build with
`build_p65_examples.bat`. Upload FLASHFS and FLASHTST via `XLOAD SERIAL`
(XMODEM-CRC), then:

```text
XRUN FLASHTST
```

Choose F, then Y on the blank/disposable flash to format and test. F destroys
the existing filesystem directory! T runs without formatting, requires both
SPITEST.BIN and SPIREN.BIN to be absent, and removes its file on success.
Never power off during formatting or the test, and back up any data first.
A failure can leave a test file; the test prints the VFS error code.

Expected stages:
```text
PASS: FORMAT / EMPTY ROOT
PASS: LAST SECTOR ERASE / LAST PAGE PROGRAM / ERASE
PASS: CREATE / WRITE / READ / EOF / SEEK
PASS: CREATE EXISTING REFUSED
PASS: ABORT preserves original
PASS: REPLACE (785 bytes) / READ / EOF
PASS: RENAME / OLD NAME ABSENT / READ
PASS: STAT exact length
PASS: DELETE / ABSENT
FLASHTST PASS
```

After confirmed format the test also verifies complete erase of the last
sector ($7FF000), programs and checks its last page ($7FFF00), erases it again,
and remounts metadata. It refuses that diagnostic when the sector is allocated.
The first data pattern is 5137 bytes (20 pages plus 17 bytes), verified byte
for byte across a 4096-byte sector boundary. The second version is 785 bytes
(3 pages plus 17), with different contents and EOF. Abort stages a page
without publishing a new directory. Each reopen remounts on-media metadata.
The test verifies sector erase, page programming and page readback through
the actual driver; it is not an exhaustive 8 MiB surface or wear test.

For formatting separately, load FLASHFMT.P65 and run `XRUN FLASHFMT`.
It erases both directory sectors and creates an empty new directory;
data sectors are erased lazily before use. This is a quick logical format,
not secure erasure of the whole chip.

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
