# Native SPI Flash kernel migration (development branch)

Target: all existing AppartusOS ROM profiles A, B, C, D, E, F and R,
not a new hardware-dependent profile. VIA PB0 MOSI, PB1 SCK, PB2 /CS0,
PB7 MISO; PA keyboard, JP1 joystick, T1 unchanged. W25Q64 (8 MiB).
No PicoVGA or EXRAM needed to format, read or write the internal medium.
Profile F needs EXRAM only to run its existing external P65 shell/BASIC.

## Current implementation (emulated tests only, unverified on hardware)

- Resident FLASHFS acceptance source and native ROM share P65F1 filesystem
  code and NOR transport. The ROM directory is streamed in 256-byte pages,
  with one 32-byte record and a 256-byte used-sector bitmap.
- Native EE0:/ .. EE4:/ paths (NOR devices on /CS0../CS4) enter one VFS
  dispatch in every profile. EE0 is always enabled; EE1..EE4 only when
  EE0:/SYSTEM.CFG contains a line `CSn=S` (storage). Other lines are ignored,
  so a missing or broken file keeps EE1..EE4 disabled. One open file or
  directory at a time, external VFS FD $FE. No P65 provider required.
  Rename between devices is refused; COPY between devices and EEINFO are not
  implemented.
- The legacy `_sd_*` storage ABI (loader, BASIC SDLOAD/SDSAVE) is served by
  EE0. No SD or PicoVGA storage code is linked in native builds.
- ROM monitor: `DIR EEn:`, `FORMAT EEn:` (confirm Y), and
  `EEWR addr size name` for recovery upload to EE0.
- To make room, EXRAM profiles (B..F, R) drop DUMP, XMAP, XTEST and the
  SDRUN/SDLOAD/SDSAVE shortcuts from ROM in native builds. EXRTEST.P65
  replaces XTEST; BASIC keeps SDLOAD/SDSAVE. Profile A keeps them.
- Blank/corrupt/no media leaves serial recovery available without format.
- Existing named builds without `--spi-dev` keep the SD backend.

## ROM budget: only profile A fits

Bytes free (negative = overflow) of the $C000-$FEFF area, `--spi-dev`, 4 MHz:

| Profile | A | B | R | E | F | C/D |
|---|---|---|---|---|---|---|
| free | 2718 | -1243 | -1292 | -1383 | -1465 | -2071 |

Profile C (and D) also fails the "OS overlaps GO program area" RAM assert.
ld65 reports only the first overflowing segment (CODE), which understates the
shortfall by the size of RODATA. B..F and R therefore do not build, the
native-spi.yml workflow fails for them, and `--spi-dev` cannot become the
default until another 1.2-2.1 KiB are freed.

## Build and first boot (experimental, profile A)

```bat
build_appartus.bat A 4 --spi-dev
build_p65_examples.bat
```

The ROM image has a distinct `_SPI_DEV.bin` suffix. A successful build is not
proof that the Flash routines work on physical hardware.

1. Back up data. Program the SPI_DEV ROM, start the board without PicoVGA.
2. On blank media boot reaches the monitor. Execute `FORMAT EE0:`, confirm Y,
   then `DIR EE0:` (empty). This is a quick logical format; do not format a
   populated volume.
3. On PC prepare the exact binary and a safe Intel HEX staging address:
   ```bat
   python tools/flash_provision.py myfile.bin file.hex
   ```
   In ROM enter LOAD, send file.hex as ASCII over serial, wait for HEX OK,
   then enter the printed EEWR command. It writes the exact file length and
   asks before replacing an existing file. The limit is 17920 bytes at
   $1800..$5DFF.
4. `DIR EE0:` lists the file. Power-cycle and list it again.

## Merge blockers / handoff

- Fit B..F and R without relaxing the hardware memory layout.
- Then make native storage unconditional, remove the SD transport from the
  build and port the Studio-based SD regression tests.
- Add a physical NOR model to Studio; today the NOR emulation exists only in
  Firmware/tests/test_native_storage.py (py65).
- Run the hardware acceptance test on a real V11 board. Only W25Q64 was
  verified on hardware, with the resident driver, not with this ROM.

The P65F1 media format remains the one specified in P65F1_SPI_STORAGE.md.
The fixed single-handle root-only format and metadata wear limitations remain.
