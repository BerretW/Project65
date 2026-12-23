# Project65 V11 firmware

The active firmware targets BigBoard 11-2-1/11-2-2 (with the V11 hardware map
shared with 11-1-1). The previous firmware tree,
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

The build scripts clear `output` before building; save any files there that
you want to keep. AppartusOS 1.8 IRQ defaults to a 4 MHz CPU/VIA clock. To
match another clock jumper, build with `set P65_CPU_MHZ=2` or
`set P65_CPU_MHZ=8` before running `build_appartus.bat`. Supported values
are 2, 4 and 8; an unset variable selects 4 MHz.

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

## 11.2 hardware revision

The 11.2.1 schematic and 11.2.2 layout add board-level resources that are not
part of the firmware's current address map: joystick selection, DMA bus
signals, a 7-segment display and an IRQ/status LED. The firmware therefore uses
the same ACIA, VIA, IRQ-latch and expansion addresses shown above.

Compared with 11.1.1, 11.2.1/11.2.2 uses a fixed 4 MHz system clock instead of
the 32 MHz source and 16/8/4/2 MHz jumper selection. Firmware builds must
continue to use the matching `P65_CPU_MHZ` setting. Studio retains the
`V11_1_1`/`11-1-1` compatibility profile name for the unchanged V11 bus model;
it does not emulate the 11.2 display, joystick or DMA additions.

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

## AppartusOS 1.8 IRQ timing

AppartusOS reserves the VIA's T1 timer and uses its IRQ1 in free-running mode:
approximately 200 interrupts per second are divided into a nominal 100 Hz
system tick (10 ms). The build's `P65_CPU_MHZ` must match the actual CPU/VIA
clock. This interval has been tested in Studio, not measured on real hardware.
The minimal build does not provide this tick. Existing `ROM_DELAY` software
delays and polling I/O are unchanged.

Assembly programs can call `OS_TICK_READ` (`$FF6C`, defined in
`src/kernel_api.inc`) to read the 16-bit count atomically: A returns the low
byte and X the high byte; Y and the caller's interrupt mask are preserved.
The count wraps modulo 65536, approximately every 655.36 seconds. For example,
this busy-waits for at least 20 ticks (about 200 ms), provided the loop is
polled at least once every 20 ticks:

```asm
    JSR OS_TICK_READ
    STA start_tick
wait_tick:
    JSR OS_TICK_READ
    SEC
    SBC start_tick
    CMP #20
    BCC wait_tick
    ; ... continue ...

start_tick: .res 1
```

In normal game loops, compare elapsed time and update when due instead of
busy-waiting. For longer intervals, subtract the full 16-bit values modulo
65536 and poll before the counter wraps.

The ISR saves registers and only acknowledges VIA T1. Programs must not
reconfigure or use T1, and must leave CPU IRQs enabled for the clock to run.
The OS disables T1's PB7 output mode; the remaining VIA functions are not
reserved by the tick.
Timer expirations can coalesce while IRQs are masked or delayed, so long
critical sections lose ticks; this is not a calibrated wall clock. Other IRQ
sources are not serviced by AppartusOS: enabling them or asserting an
expansion IRQ without a suitable handler can prevent foreground execution.

Run the timer integration test against a built Studio CLI and ROM:

```powershell
python .\tests\test_irq_tick.py --cli ..\studio\output\p65studio-cli.exe --rom .\output\APPARTUS_OS.bin --mhz 4
```

Use the ROM's configured `--mhz` value for non-default builds.
For a serial test on the board, see the
[`irq_tick_test` example](../tools/irq_tick_test/README.md).

## AppartusOS BASIC

P65 BASIC supports decimal, `$`-hex and `0b`-binary literals, one- and
two-letter numeric variables, bitwise `AND` / `OR`, `CHR$`, `INT`, `RND`,
non-blocking `GET A$`, and text output helpers
`VCLS`, `VCOLOR`, `VLOCATE`, `VPUT` and `VPRINT`. Standard PicoVGA supports 16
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
python .\tests\test_sprites256.py --cli ..\studio\output\p65studio-cli.exe --rom .\output\APPARTUS_OS.bin --map .\output\appartus_os.map --listing .\lst\appartus_basic.lst
```

The second test runs the unmodified `sprites256.bas` example and checks every
sprite packet, including IDs 0–255. Displaying all 256 sprites requires the
experimental PicoVGA 256-sprite firmware; the standard firmware and Studio's
sprite model support only 16. The test verifies CPU writes, not physical
display timing or the rendering of 256 sprites.

## Firmware contents

The active tree contains only the two V11 builds, their shared runtime,
PicoVGA/ACIA/HEX support, AppartusOS modules and the two linker configurations.
Legacy V10 chip tests, RAM tests, unused linker configurations, build output
and release packages are archived rather than included in the active firmware.
