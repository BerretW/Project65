# Native SPI Flash kernel migration (development branch)

Target: all existing AppartusOS ROM profiles A, B, C, D, E, F and R,
not a new hardware-dependent profile. VIA PB0 MOSI, PB1 SCK, PB2 /CS0,
PB7 MISO; PA keyboard, JP1 joystick, T1 unchanged. W25Q64 (8 MiB).
No PicoVGA or EXRAM needed to format, read or write the internal medium.
Profile F needs EXRAM only to run its existing external P65 shell/BASIC.

## Current implementation (unverified on hardware)

- Resident FLASHFS acceptance source and native ROM share P65F1 filesystem
  code and NOR transport. The ROM directory is streamed in 256-byte pages,
  with one 32-byte record and a 256-byte used-sector bitmap instead of the
  2048-byte resident directory plus 2048-byte allocation map.
- Native direct FLASH:/ paths enter the same VFS dispatch in every profile,
  independent of optional legacy RAM VFS / provider features. One active
  file or directory, external VFS FD $FE. No P65 provider required.
- Existing SD-specific storage ABI symbols are adapted to the native NOR
  backend for loader and BASIC compatibility. No PicoVGA SD storage packets
  in SPI development images. SD:/ is a transitional alias, not a second disk.
  The original SD module is not linked in native builds.
- Format, create, read, write, truncate via copy-on-write, seek, abort, list,
  stat, rename and delete implemented in shared filesystem code.
- Blank/corrupt/no media must leave serial recovery available without format.
  Explicit format confirmation required. No automatically destructive reset.
- Native profile F tries /SHELL.P65 from internal Flash, and newly built
  SHELL.P65 selects FLASH:/ as cwd and /AUTOEXEC.BAT on autoboot. Legacy
  shell/ROM pairs retain the historical RAM:/ cwd and SD startup behavior.
- All new source is experimental. Existing named builds without the flag
  retain the old SD backend until acceptance. Do not merge this migration
  based only on the already-passed resident FLASHFS test.

## Build and first boot (experimental)

```bat
build_appartus.bat F 4 --spi-dev
build_p65_examples.bat
```

The ROM image has a distinct `_SPI_DEV.bin` suffix. The same flag works
with A, B, C, D, E, F and R; linker overflow and BSS overlap must be fixed
without relaxing the real hardware memory layout. A successful build is not
proof that the Flash routines work on physical hardware.

1. Back up data. Program the SPI_DEV ROM, start the board without PicoVGA.
2. On blank media boot should reach recovery monitor; ESC bypasses external
   SHELL on F. Execute `FLASHFMT`, confirm Y, then `FLASHDIR` (empty).
   This is a quick logical format. Do not format a populated volume.
3. On PC prepare the exact binary and a safe Intel HEX staging address:
   ```bat
   python tools/flash_provision.py output/examples/p65/SHELL.P65 shell.hex
   ```
   In ROM enter LOAD, send shell.hex as ASCII over serial, wait for HEX OK,
   then enter the printed FLASHWR command. It writes the exact file length
   (no XMODEM padding) and requires confirmation to replace existing data.
   No module has to be loaded. Repeat for BASIC.P65 and AUTOEXEC.BAT.
   The recovery upload length is limited to 17920 bytes at $1800..$5DFF.
   Once SHELL is running, its native VFS RECV can stream larger files.
4. FLASHDIR should list them. RESET on F with EXRAM and without PicoVGA
   should boot SHELL and run the root AUTOEXEC.BAT if present. Other profiles
   continue to use their existing ROM shell/BASIC configuration.
5. Existing FLASHTST.P65 can run with choice T (no driver loaded) in an
   EXRAM profile: format first through the monitor if the media is blank.
   F mode of that test still uses the resident diagnostic interface and is
   not the native-format test. Run all native acceptance tests again.
   A/R/B must also be tested through native VFS or monitor without a driver.

## Merge blockers / handoff

- Compile and link all profiles at supported clocks. CI workflow
  native-spi.yml collects ROM/map/listing results. Do not increase ROM
  limits or silently reduce RAMDisk / shell workspace.
- Audit adapter error semantics, reset behavior and ownership (including
  module cleanup for the one native FD); audit every branch range/ca65
  include and linker assertion. Confirm legacy SD ABI compatibility and
  remove historical SD: alias after translating all callers.
- Add native monitor XMODEM receive and file-management commands as needed
  on ROM-shell profiles, so first boot and subsequent administration do not
  require EXRAM. The initial implementation provides LOAD+FLASHWR, native
  VFS read/write/rename/delete, format and list. Ensure UI exposes these.
- Add a physical NOR model to Studio and test power-loss at each erase/page
  program/metadata header boundary, blank and corrupt metadata, WIP timeout,
  unsupported JEDEC, full disk, fragmented disk, and no display/EXRAM.
- Re-run acceptance on actual V11 at 4 MHz and 2/8 MHz where supported.
  Check SPI CS0 only, keyboard port and timer behavior, and final sector.
- After all profiles pass, make native storage unconditional; remove SD
  transport from production ROM link and stop requiring FLASHFS.P65.
  SD can later be a separately loaded optional external VFS provider.

The P65F1 media format remains the one specified in P65F1_SPI_STORAGE.md.
The fixed single-handle root-only format and metadata wear limitations remain.
