# P65 executable format, version 1

P65 is a transport-independent image format for Project65 applications stored
in 16 KiB banks. All multi-byte fields are little-endian. The image starts with
a 64-byte header in bank 0, followed immediately by application bytes.

## Header layout

| Offset | Size | Field | Version 1 rule |
|---:|---:|---|---|
| `$00` | 4 | Magic | ASCII `P65C` |
| `$04` | 1 | Format version | `1` |
| `$05` | 1 | Header size | `64` |
| `$06` | 1 | Flags | Must be zero; no v1 flags are defined |
| `$07` | 1 | Bank count | 1–32; exactly `ceil(image_size / 16384)` |
| `$08` | 4 | Image size | Includes header; 65–524288 bytes |
| `$0C` | 1 | Entry bank | Zero-based bank number |
| `$0D` | 2 | Entry address | Logical address in `$8000-$BFFF` |
| `$0F` | 1 | Minimum kernel ABI | Minimum supported ABI version |
| `$10` | 4 | Image CRC32 | CRC-32/ISO-HDLC over the image |
| `$14` | 4 | Required hardware | Bit mask below; other bits are invalid |
| `$18` | 32 | Application name | Printable ASCII, NUL-terminated and zero-padded |
| `$38` | 8 | Reserved | All zero in version 1 |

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

The v1 packer rejects undefined flag bits and hardware requirement bits. ABI
compatibility and hardware availability are checked by the EXRAM build of
AppartusOS. It supports the EXRAM, identifiable PicoVGA A4/A5/A6, and A5/A6 SD
bits; audio, keyboard and joystick requirements are rejected.
The image's bank count must also fit the detected EXRAM capacity.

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
  --minimum-abi 1 `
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

The tool checks the bank layout, metadata, entry point and CRC before writing.
See the [game development guide](P65_GAME_DEVELOPMENT.md) for assembling
individual banks and running the result.
