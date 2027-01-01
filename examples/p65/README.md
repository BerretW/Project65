# P65 real-hardware acceptance test

`HWTEST.P65` exercises the P65/kernel boundary on a physical EXRAM build:

- R6551 keyboard-to-terminal round trip (enter `K`)
- advancing 100 Hz IRQ tick
- RAMDisk create/replace and byte-for-byte readback at 1, 255, 255, 256,
  257 and 1 bytes, including EOF checks
- bank-0 EXRAM API access and full write/read verification of every bank that
  is free when the test starts
- optional SD readback and optional PicoVGA character output

The program uses a one-bank image and preserves the two bytes it temporarily
tests at `$BFFE-$BFFF` of bank 0. It verifies API rejection of an invalid bank
and address. It allocates all free banks (owner `$02`), overwrites only those
banks and releases them again, also after a failure; banks owned by modules,
the RAMDisk or applications are not touched. It also replaces the RAMDisk file
`HWTEST`. Back up any data that matters and rename/remove an existing `HWTEST`
file before starting. This is not a substitute for the ROM `XTEST`, which tests
the entire card. `XTEST` is refused while anything is loaded; use `XDEL ALL`
first.

[`exramtest.asm`](exramtest.asm) builds `EXRTEST.P65`, the acceptance test for
the bank allocator and copy API. [`counter.asm`](counter.asm) builds
`COUNTER.P65`, which keeps a run counter in its own bank: each `XRUN COUNTER`
prints one more, so it shows that resident data survives other programs. The
complete physical-board procedure, with expected output, is in
[EXRAM_ACCEPTANCE.md](../../docs/p65/EXRAM_ACCEPTANCE.md).

All examples are [version 2 images](../../docs/p65/P65_FILE_FORMAT.md). Plain
applications need kernel ABI 2; images with a type other than APP or with an
extension table (the [system modules](#system-modules), `BASICEXT.P65`,
`FDCTEST.P65` and `FDCLOAD.P65`) need ABI 3. `BANKDEMO.P65` and `VGADEMO.P65`
call their second logical bank with `OS_MOD_CALL`.

[`basicext.asm`](basicext.asm) builds `BASICEXT.P65`, the official
[BASIC extension](../../docs/p65/BASIC_EXTENSION_ABI.md) with `AUTO` and
`RENUM`: `XLOAD` it, then use the commands in `BASIC`.

## System modules

Drivers, libraries and services stay resident and offer numbered interfaces; see
the [module guide](../../docs/p65/P65_MODULE_GUIDE.md) for how to write one.

| Image | Source | Shows |
|---|---|---|
| `TESTLIB.P65` | [`testlib.asm`](testlib.asm) | library exporting `$40` |
| `MODCLIENT.P65` | [`modclient.asm`](modclient.asm) | application requiring `$40`, optionally using `$1F` |
| `TESTDRV.P65` | [`testdrv.asm`](testdrv.asm) | block device `$1F` without hardware |
| `MOCKFS.P65` | [`mockfs.asm`](mockfs.asm) | generic named VFS provider, two volatile mounts |
| `VFSPTEST.P65` | [`vfsptest.asm`](vfsptest.asm) | repeatable provider smoke test, no hardware |
| `FDC.P65` | [`fdc.asm`](fdc.asm), [`fdc_core.inc65`](fdc_core.inc65) | auto-detecting floppy driver `$10`, control `$11` |
| `FDCINFO.P65` | [`fdcinfo.asm`](fdcinfo.asm) | read-only media probing, standalone or via resident FDC |
| `FDCTEST.P65` | [`fdctest.asm`](fdctest.asm) | read-only driver test |
| `FDCLOAD.P65` | [`p65_fdc_boot.asm`](p65_fdc_boot.asm), [`p65_fdc_loader.asm`](p65_fdc_loader.asm) | loads `.P65` files from a floppy through `FDC.P65` |

Load providers before the modules that require them: `XLOAD SERIAL`
`TESTLIB.P65`, then `MODCLIENT.P65` (otherwise `?MISSING IFACE`), then
`XRUN MODCLIENT`. The expected output is in
[EXRAM_ACCEPTANCE.md](../../docs/p65/EXRAM_ACCEPTANCE.md#10-system-modules-phase-5b).

## RDPACK.P65: compact the RAMDisk

[`rdpack.asm`](rdpack.asm) builds `RDPACK.P65`, the replacement of the `PACK`
command on EXRAM ROMs built with `P65_ENABLE_PACK`. Profile D no longer has it
(no ROM space next to VFS); build such a ROM from the repository root:

```bat
set P65_ENABLE_EXRAM=1
set P65_ENABLE_VFS=0
set P65_ENABLE_PACK=1
build_appartus.bat
```

It moves the
files of the EXRAM RAMDisk together, keeps their names, types, sizes and load
addresses, and releases the banks that are no longer needed. It never touches
banks of loaded modules.

```text
XLOAD SERIAL            (send RDPACK.P65)
XRUN RDPACK
```

or, with an SD card in a PicoVGA, `XLOAD /TOOLS/RDPACK.P65`, then
`XRUN RDPACK`. It stays loaded (one bank) until `XDEL RDPACK`.

| Answer | Meaning |
|---|---|
| `RAMDisk packed.` | done (also when there was nothing to move) |
| `?CLOSE FILES FIRST` | a RAMDisk file descriptor is open |
| `?INVALID RAMDISK` | damaged header, bank map or directory; nothing was changed |
| `?NO PACK SERVICE` | no EXRAM card, or a ROM without `OS_RD_MAINT` |
| `?EXRAM/P65 ERROR` | a bank copy was refused |

When the disk fills every free bank, `XLOAD` answers `?NOT ENOUGH BANKS`. Use
the RAM version `RDPACK.hex` instead: `LOAD` (send `RDPACK.hex`), then
`GO 1800`. It needs no bank and uses RAM from `$1800`; a BASIC program at `$2000`
is not affected.

Do not reset or power off the board while it runs: a file that is being moved
could be damaged. See the [hardware test](../../docs/p65/EXRAM_ACCEPTANCE.md#13-rdpack-phase-5e-b0).

## VFSTEST.P65: native VFS reading

[`vfstest.asm`](vfstest.asm) builds `VFSTEST.P65`, the hardware acceptance test
of [`OS_VFS`](../../docs/p65/VFS_ABI.md). The build also writes `VFSFIX.BIN`, a
fixed 1500-byte fixture. The test knows its size and CRC-16/XMODEM
(`SIZE 05DC CRC 79C6`), so a truncated, extended or damaged copy cannot pass.
It needs an EXRAM ROM with VFS (profile C or D) and an SD card in a PicoVGA with
the [ordering fence](../../hardware/picovga/PGA2350-SD.md#ordering-fence-required-by-project65)
firmware.

1. Copy `VFSTEST.P65` and `VFSFIX.BIN` to the SD card root and reset the board.
2. `XLOAD SD:/VFSTEST.P65`, then `XRUN`.
3. The test reads the card file, stores it as `RAM:/VFSFIX` (replacing a file of
   that name) and reads each copy 100 times, printing a dot every 10 passes.
   Expect `RAM .......... SIZE 05DC CRC 79C6`, the same line for `SD` and
   `VFSTEST PASS`. At 4 MHz this takes about a minute. Any mismatch prints
   `BAD PASS nn` and `VFSTEST FAIL`.
4. Repeat `XRUN` (descriptors and the card were released), then `SDDIR`.
5. `XLOAD FD0:/X.P65` and `XLOAD SD:/MISSING.P65` must report an error and the
   shell must stay usable.
6. Copy a shortened `VFSFIX.BIN` to the card: the run must end with
   `VFSTEST FAIL`. Restore the file afterwards.
7. Remove the card, reset and `XRUN` after loading with `XLOAD SERIAL`: the test
   prints `?VFS 03` or `?VFS 09` and `VFSTEST FAIL`.
8. Without PicoVGA, the same run prints `?VFS 02`. With firmware without the
   fence it prints `?VFS 09`, and `SDDIR` reports `?SD ERROR`.

## Prepare the board

Match `P65_CPU_MHZ` to the physical clock jumper (2, 4 or 8 MHz), connect a
19200-baud 8N1 serial terminal, then build standard and EXRAM firmware as
required. `REAL_HW_ACCEPTANCE.bas` runs with standard firmware. `HWTEST.P65`
requires an EXRAM ROM with VFS enabled (`P65_ENABLE_EXRAM=1`,
`P65_ENABLE_VFS=1`); the default EXRAM profile disables VFS and cannot run
file-descriptor readback checks.

From the repository root, run `build_p65_examples.bat`; it writes the `.P65`
files, `FDC.hex` and `RDPACK.hex` to `output/examples/p65`. CI publishes the same
directory as the `p65-examples` artifact.

## EETEST.P65: VIA SPI memory identification and bring-up

This standalone one-bank application needs the EXRAM kernel ABI 2 or newer.
It does not need a new ROM, PicoVGA or a resident driver. PORTB is dedicated
to SPI. The V11 joystick on JP1 is independent; do not connect other users
to the VIA PORTB signals while testing.

| Signal | VIA | JP8 (11-2-1 prototype) | Memory DIP/SOIC-8 |
|---|---|---|---|
| MOSI | PB0 | 4 | 5 SI/DI |
| SCK | PB1 | 6 | 6 SCK |
| /CS0 | PB2 | 8 | 1 /CS |
| MISO | PB7 | 18 | 2 SO/DO |
| /CS1..4 | PB3..6 | 10/12/14/16 | unused |
| VCC | | 1 or 2 (5 V side only) | 8 VCC, 3 /WP, 7 /HOLD |
| GND | | 19 or 20 | 4 VSS |

For 3.3 V NOR flash, use a 3.3 V supply and level conversion on all four
SPI signals. HV goes to the 5 V VIA side, LV to the 3.3 V memory side;
grounds must be common. /WP and /HOLD connect to the memory's own VCC, not
5 V on a 3.3 V part. With a BSS138-style module the pull-ups set the rise
time: the test adds settling delays for slow bit-banged SPI, but hardware
validation with an oscilloscope is still necessary. Do not add a competing
SCK pull-down to a pull-up-based translator; keep /CS high at reset.
For direct 5 V EEPROM wiring, use 10 kOhm chip-select pull-ups and a
10 kOhm SCK pull-down. MISO requires a weak pull-up for reliable detection
of the high-impedance phase. Use 100 nF bypass at the memory's VCC.
Wire with the power off. JP8 numbers refer only to BigBoard 11-2-1.

Build with `build_p65_examples.bat`. The output is
`output/examples/p65/EETEST.P65`, also in the CI `p65-examples` artifact.
Load via `XLOAD SERIAL` (send the file with XMODEM-CRC), then `XRUN EETEST`.
Alternatively use `XLOAD /EETEST.P65` with SD.

The test wakes the memory and reads the JEDEC ID ($9F) twice. Winbond
EF 40 13..18 identifies compatible W25Q40..W25Q128 geometry. If the JEDEC
reply is idle-high it reads $AB with two dummy bytes followed by three
sample bytes, twice. According to the Microchip datasheets, $29 $29 $29
identifies the 25LC512 timing, while $FF $29 $29 identifies the 25LC1024
timing (the initial FF relies on the MISO pull-up). This is a match to a
known device signature/protocol, not an exhaustive physical capacity test.

| Part | Reported capacity | ID bytes | Test |
|---|---|---|---|
| 25LC512 | 64 KiB | AB: 29 29 29 | optional write/restore at 00FFFF |
| 25LC1024 | 128 KiB | AB: FF 29 29 | optional write/restore at 01FFFF |
| W25Q40 | 512 KiB | 9F: EF 40 13 | read only |
| W25Q80 | 1 MiB | 9F: EF 40 14 | read only |
| W25Q16 | 2 MiB | 9F: EF 40 15 | read only |
| W25Q32 | 4 MiB | 9F: EF 40 16 | read only |
| W25Q64 | 8 MiB | 9F: EF 40 17 | read only |
| W25Q128 | 16 MiB | 9F: EF 40 18 | read only |
| 25LC256 | unknown automatically | no RDID | no array write |

A repeated stable ID is required before accessing the array. Unknown or
unstable IDs stop the test without writing the array. 25LC256 and similar
parts have no RDID and will require a separately configured geometry or a
user-authorized alias test in a future driver.

After identification the program checks WEL 0 -> 1 -> 0 (volatile only)
and reads a guard byte and the last byte twice. NOR flash stops here;
no program, erase or status-register write is sent. The EEPROM path asks
for explicit Y consent before writing the last byte, verifies $55 and $AA,
checks that the lower-half guard byte did not change, then restores and
verifies the original byte. Any other character skips array writes. The
write test is refused when block protection is set. Use a blank chip or back
up important data first: interruption, defective wiring or a misidentified
part can prevent successful restoration. This is not a full capacity test.

Example output for a W25Q64 (erased):

```text
P65 SPI MEMORY TEST
PB0 MOSI PB1 SCK PB2 /CS PB7 MISO
PORT B reserved for SPI (JP1 joystick independent).
JEDEC ID: $EF $40 $17
WINBOND W25Q64: 8 MiB, end 7FFFFF
STATUS: $00
PASS: WEL 0 -> 1 -> 0
GUARD BYTE: $FF
ORIGINAL LAST BYTE: $FF
EETEST PASS: NOR read only (no erase or program)
```

On failure, record the terminal output and original byte. Status timeout
can indicate MISO stuck high or a busy/unresponsive chip; WEL failure can
also indicate MISO stuck low, incorrect CS or clock/data connections.
The test uses bounded polling, does not touch PORTA/Timer 1 configuration,
leaves interrupts enabled, and leaves PORTB configured as SPI with all
chip-selects high and SCK low. It refuses to run if Timer 1 owns PB7.

Datasheets: [25LC512](https://ww1.microchip.com/downloads/en/devicedoc/22065c.pdf)
section 2.12 and [25LC1024](https://ww1.microchip.com/downloads/en/DeviceDoc/25LC1024-1-Mbit-SPI-Bus-Serial-EEPROM-20002064E.pdf)
section 3.11; [W25Q64FV](https://media.digikey.com/pdf/Data%20Sheets/Winbond%20PDFs/W25Q64FV.pdf)
JEDEC Read ID.

## FLASHFS.P65: internal SPI NOR storage

`FLASHFS.P65` mounts the W25Q64 on VIA /CS0 as `FLASH:`. Load the
driver, then `FLASHTST.P65` and run `XRUN FLASHTST`. Choose F + Y
only to format a disposable volume; T performs a test on an existing
formatted volume, failing if either reserved test filename already exists.
`FLASHFMT.P65` can format the volume separately after confirmation.

See [P65F1 internal storage](../../docs/p65/P65F1_SPI_STORAGE.md) for the
hardware acceptance procedure, exact media layout, constraints, and migration
to native SPI boot in the next ROM revision. This prototype does not replace
the current ROM's SD boot path yet.

## Floppy loader (82077AA)

`build_examples.py` builds the floppy loader
[`p65_fdc_loader.asm`](p65_fdc_loader.asm) in two forms. Both need the EXRAM
firmware, an 82077AA controller at `$C0E0` and a 1.44 MB FAT12 floppy with
`.P65` files in the root directory; they list the first nine and never write to
the disk.

- `FDCLOAD.P65` reads through the [`FDC.P65` driver](../../docs/p65/P65_MODULE_GUIDE.md#floppy-driver-fdcp65):
  `XLOAD SERIAL` (send `FDC.P65`), `XLOAD SERIAL` (send `FDCLOAD.P65`), then
  `XRUN FDCLOAD`.
- `FDC.hex` is the standalone version with its own controller code, for use
  without `FDC.P65`: `LOAD` (send `FDC.hex`), then `GO 1800`. It runs with
  interrupts disabled.
- Select a file with `1`-`9` (`0` exits). After `CRC OK - LOADED. XRUN n`, start
  it with `XRUN n`. Libraries, drivers and services report `MODULE n`; they are
  already initialised.
- Loading goes through the kernel module manager: every file is added as a new
  module and nothing resident is replaced. Use `XDEL` to make room.
- Both copy themselves or load to `$1800` and use RAM up to `$41FF`, so they
  overwrite BASIC program storage.

Studio has an 82077AA model (`fdc on`, `fdc insert disk.img` in the CLI); the
floppy path has not been run on hardware.

[`fdc.bas`](../basic/fdc.bas) is a controller check from BASIC: reset, specify,
recalibrate and read ID. It should print `ST0: 32`, `TRACK: 0` and seven result
bytes ending in `DONE`.

## BASIC checks

Upload [`REAL_HW_ACCEPTANCE.bas`](../basic/REAL_HW_ACCEPTANCE.bas) to the
AppartusOS BASIC prompt and run it. It checks integer arithmetic, `WAIT` against
the IRQ tick counter, serial `INPUT` and `RND`. Type `1`, then `12345` when
prompted.

Exercise BASIC persistence manually:

```text
SAVE HWTBASIC
NEW
LOAD HWTBASIC
LIST
RUN
```

Compare `LIST` with the supplied source, enter the prompted values, and repeat
the save/load cycle to test replacement. This replaces any existing `HWTBASIC`
file. Run [`exram512_test.bas`](../basic/exram512_test.bas) only when ready for
a destructive whole-card test; it detects 8 or 32 banks and overwrites every
byte of every detected bank. The ROM shell's `XTEST` is preferred because it
also checks the active bank.

## P65 checks

Use the EXRAM AppartusOS build. Upload by `XLOAD SERIAL` with XMODEM-CRC or
`XLOAD /HWTEST.P65` with an SD-capable PicoVGA, then run `XRUN`. The application
returns to the shell with `RTS`.

`ALL REQUIRED P65 TESTS PASSED` is the final serial result. A printed
`PASS: PicoVGA output` still requires visually checking the VGA display.
Missing PicoVGA/SD are reported as optional skips.

## Optional SD fixture

For the SD readback test, create `/HWTEST.TXT` in the SD card root. Its exact
11 bytes must be ASCII `P65-SD-OK` followed by CR LF, with no BOM or final
extra newline. If there is no SD-capable PicoVGA, the program reports a skip.

## Optional-device manual checks

At the BASIC prompt, with PicoVGA fitted, run:

```basic
POKE $C0F6,7:POKE $C0F7,128:POKE $C0F0,80
```

It sets white text, clears the screen and prints `P`.
For SD driver checks, use `SDDIR` and `SDLOAD /HWTEST.TXT`; without the
SD-capable PicoVGA both should report `?SD ERROR ?NO DEVICE`.

For the P65 SD fixture, use `XLOAD /HWTEST.P65` only after adding the
`/HWTEST.TXT` fixture. `FULL512.P65` exercises a maximum-sized transfer and
image CRC on an empty 32-bank card: start `XLOAD SERIAL`, send the file using
XMODEM-CRC, check for `EXRAM OK`, then run `XRUN` and verify `HELLO FROM P65`.
An 8-bank/128 KiB card must reject this oversized image with
`?NOT ENOUGH BANKS` and keep the resident modules unchanged.

Use [`irq_tick_test`](../irq_tick_test/README.md) with a stopwatch for the
nominal 100 Hz wall-clock check; `HWTEST.P65` only checks that ticks advance.
Repeat timing and serial tests at each supported clock/firmware pairing. Run
`XTEST` before the application test (after `XDEL ALL` if anything is loaded) and
confirm its reported bank count.

Record the board revision, detected bank count, CPU clock, firmware profile,
test output and any visual artifacts with the hardware results. Emulator success
does not verify electrical timing, bus integrity or physical SD behavior.

## Dynamic VFS provider smoke test (external BASIC kernel only)

Load `MOCKFS.P65` followed by `VFSPTEST.P65` over serial or SD and run
`XRUN VFSPTEST` three times. Each run should report `TEST0: WRITE/READ, DRIVER
PIN OK`, `TEST1: INDEPENDENT MOUNT OK`, then `VFSPTEST PASS`. No change to SD or
RAMDisk contents; uses fixed RAM scratch `$1800–$191F` and two small EXRAM files
inside the driver. `XDEL MOCKFS` releases the two names; reloading it restores
initial contents. See [VFS provider ABI](../../docs/p65/VFS_ABI.md#4-p65-provider-contract-and-lifetime-implemented-basic-free-exram).


### FAT12.P65 / FATTEST.P65

Read/write root-only FAT12/VFAT 12.3 provider for standard PC FAT12 floppies
(360/720/1200/1440 KiB). Requires the external-BASIC kernel with VFS workspace
support and the universal FDC.P65 already loaded. It automatically detects
the standard PC geometries, including 360 KiB double-step media (read-only).
Fixed-profile FDC360/FDC720/FDC1200/FDC1440/FDC360HD remain available.
Use FDCINFO for diagnostics; FORMAT FD0: 360K (or 720K/1200K/1440K) after
unloading FAT12 to format an expendable disk. See the [module guide](../../docs/p65/P65_MODULE_GUIDE.md#format-a-floppy).
Registers FD0: dynamically, no filesystem code in ROM. Copy the build output
VFSFIX.BIN to the root of a formatted floppy, load FAT12.P65 and FATTEST.P65,
and run XRUN FATTEST. Expected FD0 SIZE 05DC CRC 79C6 and FATTEST PASS.
FATTEST itself is read-only. Test COPY or BASIC SAVE on a backed-up spare floppy. See [VFS ABI](../../docs/p65/VFS_ABI.md#41-fat12p65-floppy-filesystem)
for scope, workspace ABI and failure behaviour.

- **SHELL.P65** — optional [external shell profile](../../docs/p65/EXTERNAL_SHELL.md); copy to SD:/SYSTEM/SHELL.P65 or SD:/SHELL.P65.
