# P65 executable format, version 2

P65 is a transport-independent image format for Project65 applications stored
in 16 KiB banks. All multi-byte fields are little-endian. The image starts with
a 64-byte header in logical bank 0, followed immediately by application bytes.

**Bank numbers in a version 2 image are logical.** Logical bank 0 is the first
16 KiB of the image, logical bank 1 the next, and so on. The loader places them
in any free physical banks, so a program must reach its other banks through
[`OS_MOD_CALL` or `OS_MOD_BANK`](P65_APPLICATION_ABI.md#calls-between-banks),
never by physical bank number.

## Three independent versions

| Version | Where | Current | Meaning |
|---|---|---:|---|
| Format version | header `$04` | 2 | layout of the file and header |
| Kernel ABI version | header `$0F`, `P65_KERNEL_ABI` | 3 | oldest kernel the program runs on |
| Module interface version | header `$39` | 1 | contract between the kernel and a module of that type |

A loader refuses a format it does not know, a minimum ABI newer than its own
and an interface version other than the one it implements.

## Header layout

| Offset | Size | Field | Version 2 rule |
|---:|---:|---|---|
| `$00` | 4 | Magic | ASCII `P65C` |
| `$04` | 1 | Format version | `2` |
| `$05` | 1 | Header size | `64` |
| `$06` | 1 | Flags | Must be zero; no flags are defined |
| `$07` | 1 | Bank count | 1–32; exactly `ceil(image_size / 16384)` |
| `$08` | 4 | Image size | Includes header; 65–524288 bytes |
| `$0C` | 1 | Entry bank | Logical bank, below the bank count |
| `$0D` | 2 | Entry address | Address in `$8000-$BFFF` |
| `$0F` | 1 | Minimum kernel ABI | At most 3 |
| `$10` | 4 | Image CRC32 | CRC-32/ISO-HDLC over the image |
| `$14` | 4 | Required hardware | Bit mask below; other bits are invalid |
| `$18` | 32 | Application name | Printable ASCII, NUL-terminated and zero-padded |
| `$38` | 1 | Module type | `1` APP, `2` DRIVER, `3` LIBRARY, `4` BASIC_EXT ([ABI](BASIC_EXTENSION_ABI.md)), `5` SERVICE |
| `$39` | 1 | Module interface version | `1` |
| `$3A` | 2 | Initialization entry | Bank 0 address, 0 = none |
| `$3C` | 2 | Shutdown entry | Bank 0 address, 0 = none |
| `$3E` | 2 | Extension table | Bank 0 address of the [interface table](P65_MODULE_GUIDE.md#extension-table), 0 = none |

Non-zero addresses at `$3A-$3F` and the entry point must lie in the image, at or
after byte 64. The firmware checks them after the image has been received and
removes it when they are wrong.

The entry point resolves to
`entry_bank * $4000 + (entry_address - $8000)` in the image. It must be at or
after byte 64 and before `image_size`. Padding added by a transport or a flash
programmer is not part of the image and does not affect its size or CRC.

CRC32 uses the standard reflected CRC-32/ISO-HDLC algorithm (polynomial
`$EDB88320`, initial and final XOR `$FFFFFFFF`). For the calculation, bytes
`$10-$13` of the header are treated as zero.

### Required hardware bits

| Bit | Mask | Resource |
|---:|---:|---|
| 0 | `$00000001` | EXRAM |
| 1 | `$00000002` | PicoVGA |
| 2 | `$00000004` | Audio hardware |
| 3 | `$00000008` | Keyboard |
| 4 | `$00000010` | Joystick |
| 5 | `$00000020` | SD storage |

The packer rejects undefined flag bits and hardware requirement bits. ABI
compatibility and hardware availability are checked by the EXRAM build of
AppartusOS. It supports the EXRAM, identifiable PicoVGA A4/A5/A6, and A5/A6 SD
bits; audio, keyboard and joystick requirements are rejected. The image needs
as many free banks as its bank count.

## Optional build provenance (P65B)

The official example builder appends a 48-byte metadata footer when it fits
in the existing last bank. The header, entry addresses and logical bank
count are unchanged; the footer is included in image size and CRC32.

| Footer offset | Bytes | Value |
|---|---:|---|
| 0 | 4 | ASCII `P65B` |
| 4 | 40 | Uppercase hexadecimal Git commit SHA-1 |
| 44 | 1 | C = clean Git checkout, D = dirty checkout |
| 45 | 3 | Zero |

Older images and images with insufficient spare bytes (e.g. FULL512)
remain valid v2 images without metadata. `XVER <id|name>` in SHELL.P65
prints the loaded header CRC32 and Git commit or GIT UNKNOWN. Provenance
is informational, not an authenticity guarantee; a dirty build cannot
be reconstructed from its base commit alone. The examples build saves
a P65BUILD.TXT catalog with filenames, CRC32, lengths, commit and SHA256.
On a PC use `python tools/build_identity.py --inspect FILE.P65`.

## Version 1 images

Version 1 addressed banks physically (bank 0 to n-1), which a resident loader
cannot guarantee. The firmware refuses them with `?OLD P65 (V1)` before it
changes anything; the Python tools and Studio reject them too. Rebuild the
program: replace `OS_BANK_CALL` with `OS_MOD_CALL` and fixed bank numbers with
`OS_MOD_BANK`, then pack it again.

## Creating an image

`tools/p65pack.py` is a Python-standard-library CLI and does not require Studio.
Provide ordered binary banks with logical origin `$8000`. Bank 0 must reserve
its first 64 bytes for the header. Every bank before the final one must contain
exactly 16 KiB; the last may be shorter. Its actual length, not transport
padding, determines the image size.

```powershell
python .\tools\p65pack.py `
  --name HELLO `
  --entry-bank 0 `
  --entry-address 0x8040 `
  --required-hardware 0 `
  .\HELLO.P65 .\build\bank00.bin
```

For a full-size flash-programmer image padded with `$FF` (without changing the
declared image size or CRC), include `--flash-output` before the positional
output and bank paths:

```powershell
python .\tools\p65pack.py `
  --name HELLO `
  --entry-bank 0 `
  --entry-address 0x8040 `
  --flash-output .\HELLO-flash.bin `
  .\HELLO.P65 .\build\bank00.bin
```

The tool checks the bank layout, metadata, entry point, extension table and CRC
before writing. Modules take `--type driver|library|service`,
`--init-address`, `--shutdown-address` and `--extension-table`; see the
[module guide](P65_MODULE_GUIDE.md#writing-a-module). The minimum kernel ABI
defaults to 2 for a plain application and 3 otherwise.
See the [game development guide](P65_GAME_DEVELOPMENT.md) for assembling
individual banks and running the result.
