# Project65 V11 firmware

The active firmware targets BigBoard 11-1-1 only. The previous firmware tree,
including V10-specific tests, builds and release artifacts, is preserved in
[`../archive/Firmware_v10_2_1/`](../archive/Firmware_v10_2_1/).

## Builds

Install cc65 (`cc65`, `ca65`, `ld65`) on `PATH`, then run from this directory:

```bat
build_minimal.bat
build_appartus.bat
```

Both produce a 16 KiB image for one 39SF010 bank. The linker places firmware
from `$C100`; the first `$100` bytes are `$FF` because `$C000-$C0FF` is the I/O
page:

- `output/MIN_ROM.bin`: ACIA bootloader, EWOZ monitor and Intel HEX loader.
- `output/APPARTUS_OS.bin`: shell, BASIC, file I/O and an 8 KiB RAMDisk.

JP10 statically selects the flash address bits A14-A16. With all three grounded,
these images target bank 0. The 39SF010 has 128 KiB total, but only one 16 KiB
bank is visible to the CPU at a time; these builds produce one full bank, not a
full-chip image, and do not switch banks at runtime. The V11 Studio profile
accepts these 16 KiB bank images (and continues to support legacy 8 KiB images).
The active builds target IC10 (39SF010). IC11 (28C256) shares its ROM select,
read-enable and data bus in the schematic; do not populate both devices together.

## V11 hardware map

| Address | Device |
|---|---|
| `$0000-$7FFF` | 32 KiB internal RAM |
| `$8000-$BFFF` | MMU windows; not used by this firmware |
| `$C000-$C00F` | R6551 ACIA |
| `$C010-$C01F` | Single W65C22 VIA (IRQ1, parallel port) |
| `$C020-$C02F` | IRQ status latch |
| `$C030-$C0FF` | ISA CS3-CS15 expansion windows |
| `$C100-$FFFF` | Selected 39SF010 ROM bank |

PicoVGA is assigned to CS15, with its registers at `$C0F0-$C0F7`. Both builds
initialize it during startup, and EWOZ mirrors output to the display. AppartusOS
keeps its serial shell on ACIA and additionally exposes the write-only `PICO`
file device and PicoVGA jump-table calls.

The V11 board has no VIA-generated NMI source. `ROM_NMI_INIT` remains as a
compatibility no-op; the NMI vector is still available to external sources.
Intel HEX data records and AppartusOS RAMDisk save/run operations are checked
against internal RAM. The loader accepts only zero-based Intel HEX type 02/04
records; non-zero extended bases are rejected. The MMU windows are deliberately
not treated as RAM.

## AppartusOS BASIC

P65 BASIC supports decimal, `$`-hex and `0b`-binary literals, one- and
two-letter numeric variables, bitwise `AND` / `OR`, `CHR$`, `INT`, `RND`,
non-blocking `GET A$`, and text output helpers
`VCLS`, `VCOLOR`, `VLOCATE`, `VPUT` and `VPRINT`. PicoVGA also supports four
16×16 sprites via its own protocol; C64 VIC-II sprites and SID sound are not
compatible. The game port and full language
subset are documented in [`../basid.md`](../basid.md) and demonstrated by
[`examples/space_defender.bas`](examples/space_defender.bas).
Real-hardware validation (user-confirmed): BASIC programs upload quickly, and
`space_defender.bas` runs on BigBoard 11-1-1 with PicoVGA on CS15. This confirms
the tested game path, not arbitrary PicoVGA write timing or workloads.

After building AppartusOS, the sprite game and BASIC variable regression
checks can be run with Python and the built Studio CLI:

```powershell
python .\tests\test_sprite_game.py --cli ..\studio\output\p65studio-cli.exe --rom .\output\APPARTUS_OS.bin --map .\output\appartus_os.map --listing .\lst\appartus_basic.lst
```

## Firmware contents

The active tree contains only the two V11 builds, their shared runtime,
PicoVGA/ACIA/HEX support, AppartusOS modules and the two linker configurations.
Legacy V10 chip tests, RAM tests, unused linker configurations, build output
and release packages are archived rather than included in the active firmware.
